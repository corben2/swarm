defmodule Swarm.SessionTest do
  use ExUnit.Case, async: false

  alias Swarm.FakeLLM

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    Swarm.Workflows.clear()
    Swarm.Agents.reset()
    File.write!(Path.join(dir, "README.md"), "# A project")
    on_exit(fn -> Enum.each(Sluice.list(), &Sluice.cancel(&1.id)) end)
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

  defp tool_result(request), do: FakeLLM.last(request).content

  test "the lead writes a workflow, runs it, and keeps talking", %{root: root} do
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

    {:ok, id} = Swarm.start_session("review lib", root: root, subscribe: :all)

    # The workflow runs as a child of the session.
    assert_receive {:sluice, ^id, {:child_started, _, Swarm.AgentWorkflow}}, 1_000
    assert_receive {:sluice, ^id, {:action_finished, {:llm, 3, 0}, {:ok, %{text: reply}}}}, 1_000
    assert reply == "Reviews: quality ok / security ok"
    assert [%{name: "two_reviews"}] = Swarm.Workflows.list()

    :ok = Swarm.send(id, "thanks")

    assert_receive {:sluice, ^id, {:action_finished, {:llm, 4, 0}, {:ok, %{text: "any time"}}}},
                   1_000

    :ok = Swarm.finish(id)
    assert_receive {:sluice, ^id, {:stopped, {:ok, %{text: "any time", turns: 4}}}}, 1_000
  end

  test "background workflows run under the session and stop when it's cancelled", %{root: root} do
    test = self()

    {:ok, _} =
      Swarm.Workflows.save("slow", "Asks a worker", ~S"""
      def init(_), do: {:next, {:work, {Actions, :agent, ["Worker", "take your time"]}}, nil}
      def handle_output({:work, {:ok, answer}}, _), do: {:stop, answer}
      """)

    FakeLLM.respond_with(fn request ->
      case {FakeLLM.who(request), FakeLLM.last(request)} do
        {"lead", %{role: :user}} ->
          FakeLLM.calls([{"st", "start_workflow", %{"name" => "slow"}}])

        {"lead", %{role: :tool}} ->
          FakeLLM.text("started it: " <> FakeLLM.last(request).content)

        {"worker", _} ->
          send(test, {:worker_busy, self()})
          Process.sleep(:infinity)
      end
    end)

    {:ok, id} = Swarm.start_session("do the slow thing", root: root, subscribe: :all)
    assert_receive {:worker_busy, _}, 1_000

    assert_receive {:sluice, ^id,
                    {:action_finished, {:llm, 2, 0}, {:ok, %{text: "started it: " <> _}}}},
                   1_000

    assert %{
             children: [
               %{module: Swarm.AgentWorkflow, children: [%{module: Sluice.AI.DynamicAgent}]}
             ]
           } =
             Swarm.tree(id)

    [%{pid: workflow}] = Sluice.children(id)
    ref = Process.monitor(workflow)

    assert :ok = Swarm.cancel(id)
    assert_receive {:DOWN, ^ref, :process, ^workflow, {:shutdown, :cancelled}}
  end

  test "the lead defines an agent and hands it work", %{root: root} do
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
             }}
          ])

        {"lead", %{role: :tool, tool_call_id: "d"}} ->
          FakeLLM.calls([{"a", "ask_agent", %{"name" => "Poet", "task" => "a haiku about BEAM"}}])

        {"lead", %{role: :tool, tool_call_id: "a"} = last} ->
          FakeLLM.text(last.content)

        {"worker", %{role: :user, content: task}} ->
          send(test, {:poet, request.system, task})
          FakeLLM.text("processes hum along")
      end
    end)

    {:ok, id} = Swarm.start_session("write me a poem", root: root, subscribe: :all)
    assert_receive {:poet, "You write haiku.", "a haiku about BEAM"}, 1_000

    assert_receive {:sluice, ^id,
                    {:action_finished, {:llm, 3, 0}, {:ok, %{text: "processes hum along"}}}},
                   1_000

    assert {:ok, %{system: "You write haiku."}} = Swarm.Agents.get("Poet")
  end

  test "the lead can only check on workflows in its own session" do
    assert {:error, "nope isn't a workflow in this session"} =
             Swarm.Tools.Workflows.workflow_status(%{"id" => "nope"})
  end

  test "agent definitions are checked" do
    assert {:error, _} = Swarm.Agents.define("bad name", %{system: "x", description: "x"})

    assert {:error, "tools must be a list of: files"} =
             Swarm.Agents.define("Ok", %{system: "x", description: "x", tools: ["shell"]})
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
