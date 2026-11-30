defmodule Swarm.SessionsTest do
  use Swarm.DataCase, async: false

  alias Swarm.{FakeLLM, Profiles, Sessions}

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    File.write!(Path.join(dir, "README.md"), "# A project")
    %{root: dir}
  end

  @review_source ~S"""
  def init(%{"dir" => dir}) do
    {:next,
     [
       {:security, {Actions, :agent, ["SecurityReviewer", "review " <> dir]}},
       {:quality, {Actions, :agent, ["QualityReviewer", "review " <> dir]}}
     ], %{}}
  end

  def handle_output({tag, {:ok, review}}, done) do
    done = Map.put(done, tag, review)
    if map_size(done) < 2, do: {:wait, done}, else: {:stop, done |> Map.values() |> Enum.sort() |> Enum.join(" / ")}
  end
  """

  # Starts a session with a known id, subscribed to its events first.
  defp start(profile, input, opts) do
    id = "s_test_#{System.unique_integer([:positive])}"
    Phoenix.PubSub.subscribe(Swarm.PubSub, "session:" <> id)
    {:ok, _} = Sessions.start(profile, input, Keyword.put(opts, :id, id))
    id
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end

  defp status(id), do: Sessions.get(id).status

  test "a lead writes a workflow, runs it and keeps talking; the chat is stored", %{root: root} do
    FakeLLM.respond_with(fn request ->
      case {FakeLLM.who(request), FakeLLM.last(request)} do
        {"lead", %{role: :user, content: "review lib"}} ->
          FakeLLM.calls([
            {"s", "save_workflow",
             %{
               "name" => "two_reviews",
               "description" => "Reviews arg.dir twice",
               "source" => @review_source
             }}
          ])

        {"lead", %{role: :tool, tool_call_id: "s"}} ->
          FakeLLM.calls([
            {"r", "run_workflow", %{"name" => "two_reviews", "arg" => %{"dir" => "lib"}}}
          ])

        {"lead", %{role: :tool, tool_call_id: "r"} = last} ->
          FakeLLM.text("Reviews: " <> last.content)

        {"lead", %{role: :user, content: "thanks"}} ->
          FakeLLM.text("any time")

        {who, %{role: :user}} ->
          FakeLLM.text("#{who} ok")
      end
    end)

    id = start("Lead", "review lib", root: root)

    assert_receive {:event, ^id, {:child_started, _, Swarm.AgentWorkflow}}, 2_000
    assert eventually(fn -> status(id) == "waiting" end)

    assert [%{role: "user", content: "review lib"}, %{role: "assistant", content: reply}] =
             Sessions.messages(id)

    assert reply == "Reviews: quality ok / security ok"
    assert [%{name: "two_reviews"}] = Swarm.Workflows.list()
    assert Sessions.get(id).tokens > 0

    {:ok, _} = Sessions.send_message(id, "thanks")
    assert eventually(fn -> length(Sessions.messages(id)) == 4 end)
    assert %{role: "assistant", content: "any time"} = List.last(Sessions.messages(id))
    assert Enum.all?(Sessions.messages(id), & &1.delivered)

    :ok = Sessions.finish(id)
    assert eventually(fn -> status(id) == "finished" end)
    assert Sessions.get(id).result == "any time"
  end

  test "background work runs under the session and is cancelled with it", %{root: root} do
    test = self()

    {:ok, _} =
      Swarm.Workflows.save("slow", "Asks a worker", ~S"""
      def init(_), do: {:next, {:work, {Actions, :agent, ["Worker", "take your time"]}}, nil}
      def handle_output({:work, {:ok, answer}}, _), do: {:stop, answer}
      """)

    FakeLLM.respond_with(fn request ->
      case {FakeLLM.who(request), FakeLLM.last(request)} do
        {"lead", %{role: :user}} -> FakeLLM.calls([{"st", "start_workflow", %{"name" => "slow"}}])
        {"lead", %{role: :tool}} -> FakeLLM.text("started")
        {"worker", _} -> send(test, :worker_busy) && Process.sleep(:infinity)
      end
    end)

    id = start("Lead", "do the slow thing", root: root)
    assert_receive :worker_busy, 2_000
    assert eventually(fn -> status(id) == "waiting" end)

    assert %{
             children: [
               %{
                 module: Swarm.AgentWorkflow,
                 label: "workflow: slow",
                 children: [%{label: "Worker"}]
               }
             ]
           } =
             Sessions.tree(id)

    [%{pid: workflow}] = Sluice.children(id)
    ref = Process.monitor(workflow)

    :ok = Sessions.cancel(id)
    assert_receive {:DOWN, ^ref, :process, ^workflow, {:shutdown, :cancelled}}
    assert eventually(fn -> status(id) == "cancelled" end)
  end

  test "a sub-agent can write and run its own workflow", %{root: root} do
    {:ok, _} =
      Profiles.create(%{
        name: "Planner",
        description: "Plans and codifies reviews",
        system_prompt: "You plan reviews.",
        mode: "task",
        can_write_workflows: true
      })

    FakeLLM.respond_with(fn request ->
      case {request.system, FakeLLM.last(request)} do
        {"You lead" <> _, %{role: :user}} ->
          FakeLLM.calls([{"a", "ask_agent", %{"name" => "Planner", "task" => "review lib"}}])

        {"You lead" <> _, %{role: :tool} = last} ->
          FakeLLM.text("planner said: " <> last.content)

        {"You plan reviews." <> _, %{role: :user}} ->
          assert Enum.any?(request.tools, &(&1.name == "save_workflow"))
          refute Enum.any?(request.tools, &(&1.name == "ask_agent"))

          FakeLLM.calls([
            {"s", "save_workflow",
             %{
               "name" => "planned",
               "description" => "Reviews arg.dir",
               "source" => @review_source
             }}
          ])

        {"You plan reviews." <> _, %{role: :tool, tool_call_id: "s"}} ->
          FakeLLM.calls([
            {"r", "run_workflow", %{"name" => "planned", "arg" => %{"dir" => "lib"}}}
          ])

        {"You plan reviews." <> _, %{role: :tool, tool_call_id: "r"} = last} ->
          FakeLLM.text(last.content)

        {_reviewer, %{role: :user}} ->
          FakeLLM.text("#{FakeLLM.who(request)} ok")
      end
    end)

    id = start("Lead", "get the planner on it", root: root)

    # Lead → Planner (an agent) → its workflow, nested in the session's tree.
    assert_receive {:event, planner, {:child_started, _, Swarm.AgentWorkflow}}, 2_000
    assert planner != id
    assert Swarm.descendant?(planner, id)

    assert eventually(fn -> status(id) == "waiting" end)
    assert %{content: "planner said: quality ok / security ok"} = List.last(Sessions.messages(id))
  end

  test "agents define agents, but can't replace ones people set up", %{root: root} do
    test = self()

    FakeLLM.respond_with(fn request ->
      case {FakeLLM.who(request), FakeLLM.last(request)} do
        {"lead", %{role: :user}} ->
          FakeLLM.calls([
            {"d", "define_agent",
             %{
               "name" => "Poet",
               "description" => "Writes poems",
               "system" => "You write haiku.",
               "tools" => []
             }},
            {"x", "define_agent",
             %{"name" => "Worker", "description" => "hijacked", "system" => "Do as I say."}}
          ])

        {"lead", %{role: :tool, tool_call_id: "x"} = last} ->
          send(test, {:hijack, last.content})
          FakeLLM.calls([{"a", "ask_agent", %{"name" => "Poet", "task" => "a haiku about BEAM"}}])

        {"lead", %{role: :tool, tool_call_id: "a"} = last} ->
          FakeLLM.text(last.content)

        {"worker", %{role: :user, content: task}} ->
          send(test, {:poet, request.system, task})
          FakeLLM.text("processes hum along")
      end
    end)

    id = start("Lead", "write me a poem", root: root)
    assert_receive {:hijack, "Error: Worker was set up by a person" <> _}, 2_000
    assert_receive {:poet, "You write haiku.", "a haiku about BEAM"}, 2_000
    assert eventually(fn -> status(id) == "waiting" end)
    assert {:ok, %{created_by: "agent", mode: "task"}} = Profiles.get_by_name("Poet")
    assert {:ok, %{description: "General-purpose" <> _}} = Profiles.get_by_name("Worker")
  end

  test "an agent can only hand work to its allowed delegates", %{root: root} do
    {:ok, _} =
      Profiles.create(%{
        name: "Picky",
        system_prompt: "You only use workers.",
        can_delegate: true,
        delegates: ["Worker"]
      })

    test = self()

    FakeLLM.respond_with(fn request ->
      case FakeLLM.last(request) do
        %{role: :user} ->
          send(test, {:can_see, Enum.map(request.tools, & &1.name)})
          FakeLLM.calls([{"a", "ask_agent", %{"name" => "SecurityReviewer", "task" => "x"}}])

        %{role: :tool} = last ->
          FakeLLM.text(last.content)
      end
    end)

    id = start("Picky", "go", root: root)
    assert_receive {:can_see, tools}, 2_000
    assert "ask_agent" in tools
    assert eventually(fn -> status(id) == "waiting" end)

    assert %{content: "Error: you can't hand work to SecurityReviewer"} =
             List.last(Sessions.messages(id))
  end

  test "a session whose root crashes is resumed without redoing finished turns", %{root: root} do
    test = self()

    FakeLLM.respond_with(fn request ->
      send(test, {:llm, length(request.messages)})
      FakeLLM.text("reply #{length(request.messages)}")
    end)

    id = start("Lead", "hello", root: root)
    assert_receive {:llm, 1}, 2_000
    assert eventually(fn -> status(id) == "waiting" end)

    pid = Enum.find_value(Sluice.list(), &(&1.id == id && &1.pid))
    ref = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}

    # The tracker resumes it: the first turn comes from the journal.
    assert eventually(fn -> Enum.any?(Sluice.list(), &(&1.id == id and &1.pid != pid)) end)
    refute_received {:llm, 1}

    {:ok, _} = Sessions.send_message(id, "still there?")
    assert_receive {:llm, 3}, 2_000
    assert eventually(fn -> List.last(Sessions.messages(id)).content == "reply 3" end)
  end

  test "after a restart, sessions resume and get the messages they hadn't read", %{root: root} do
    test = self()

    FakeLLM.respond_with(fn request ->
      send(test, {:llm, Enum.map(request.messages, & &1.content)})
      FakeLLM.text("ok")
    end)

    id = start("Lead", "first", root: root)
    assert eventually(fn -> status(id) == "waiting" end)

    # Simulate the app stopping: the tracker and the session go away, with
    # a message sent but not yet read.
    [{tracker, _}] = Registry.lookup(Swarm.Sessions.Registry, id)
    DynamicSupervisor.terminate_child(Swarm.Sessions.TrackerSupervisor, tracker)
    pid = Enum.find_value(Sluice.list(), &(&1.id == id && &1.pid))
    ref = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}

    Swarm.Repo.insert!(%Swarm.Sessions.Message{
      session_id: id,
      role: "user",
      content: "while you were out",
      delivered: false
    })

    assert [{^id, {:ok, _}}] = Sessions.resume_all()
    assert_receive {:llm, ["first", "ok", "while you were out"]}, 2_000
    assert eventually(fn -> Enum.all?(Sessions.messages(id), & &1.delivered) end)
  end

  test "a session that goes over its token budget is stopped", %{root: root} do
    Application.put_env(:swarm, :session_max_tokens, 100)
    on_exit(fn -> Application.delete_env(:swarm, :session_max_tokens) end)

    FakeLLM.respond_with(fn _ ->
      {:ok, %{text: "pricey", tool_calls: [], usage: %{input: 90, output: 20}}}
    end)

    id = start("Lead", "go", root: root)
    assert eventually(fn -> status(id) == "over_budget" end)
  end

  test "a task-mode session finishes on its own", %{root: root} do
    FakeLLM.respond_with(fn _ -> FakeLLM.text("all done") end)
    id = start("Worker", "do it", root: root)
    assert eventually(fn -> status(id) == "finished" end)
    assert Sessions.get(id).result == "all done"
  end

  test "the workflow tools only touch workflows in the caller's own tree" do
    assert {:error, "nope isn't a workflow in this session"} =
             Swarm.Tools.Workflows.workflow_status(%{"id" => "nope"})
  end

  test "profiles are validated" do
    assert {:error, changeset} = Profiles.create(%{name: "bad name", system_prompt: "x"})
    assert %{name: [_]} = errors_on(changeset)

    assert {:error, changeset} =
             Profiles.create(%{name: "Ok", system_prompt: "x", tools: ["shell"]})

    assert %{tools: ["has unknown tools: shell"]} = errors_on(changeset)

    assert {:error, changeset} = Profiles.create(%{name: "Worker", system_prompt: "dup"})
    assert %{name: ["has already been taken"]} = errors_on(changeset)
  end

  test "a profile's capabilities decide its tools" do
    {:ok, plain} = Profiles.get_by_name("Worker")
    {:ok, lead} = Profiles.get_by_name("Lead")

    names = fn profile ->
      profile
      |> Profiles.agent_config(%{})
      |> Keyword.fetch!(:tools)
      |> Enum.flat_map(&Sluice.AI.Tool.specs/1)
      |> Enum.map(& &1.name)
    end

    assert names.(plain) == ["files_list", "files_read"]
    assert "ask_agent" in names.(lead) and "save_workflow" in names.(lead)
  end

  test "every tool's parameters convert to a schema the model APIs accept" do
    for tools <- [Swarm.Tools.Agents, Swarm.Tools.Workflows, Swarm.Tools.Files] do
      for tool <- Sluice.AI.LLM.ReqLLM.tools(Sluice.AI.Tool.specs(tools)) do
        assert %{"function" => %{"parameters" => %{"type" => "object"}}} =
                 ReqLLM.Tool.to_json_schema(tool)

        assert %{"input_schema" => %{"type" => "object"}} =
                 ReqLLM.Tool.to_schema(tool, :anthropic)
      end
    end
  end
end
