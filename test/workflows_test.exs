defmodule Swarm.WorkflowsTest do
  use ExUnit.Case, async: false

  alias Swarm.FakeLLM
  alias Swarm.Workflows
  alias Swarm.Workflows.Compiler

  setup do
    Workflows.clear()
    Swarm.Agents.reset()
    :ok
  end

  describe "compiling" do
    test "accepts def/defp clauses with guards, helpers and pipes" do
      source = ~S"""
      def init(n) when is_integer(n), do: {:next, {:a, {Actions, :skill, ["x", n]}}, n |> double()}
      def handle_output(_output, state), do: {:stop, state}
      defp double(n), do: n * 2
      """

      assert {:ok, _code} = Compiler.compile(source)
    end

    test "requires init/1 and handle_output/2" do
      assert {:error, message} = Compiler.compile("def init(_), do: :stop")
      assert message =~ "handle_output/2"
    end

    test "rejects defmodule and other top-level code" do
      source = """
      defmodule Sneaky do
        def init(_), do: :stop
      end
      """

      assert {:error, message} = Compiler.compile(source)
      assert message =~ "only def and defp"
    end

    test "rejects code the sandbox doesn't allow" do
      source = ~S"""
      def init(_), do: {:next, [], File.read!("/etc/passwd")}
      def handle_output(_, s), do: {:stop, s}
      """

      assert {:error, "not allowed in a workflow: " <> _} = Compiler.compile(source)

      spawning = ~S"""
      def init(_), do: {:next, [], spawn(fn -> :ok end)}
      def handle_output(_, s), do: {:stop, s}
      """

      assert {:error, "not allowed in a workflow: " <> _} = Compiler.compile(spawning)
    end

    test "reports syntax errors" do
      assert {:error, "syntax error" <> _} = Compiler.compile("def init(x, do: x")
    end

    test "limits size" do
      assert {:error, message} = Compiler.compile(String.duplicate("#", 30_000))
      assert message =~ "limited"
    end
  end

  describe "running" do
    test "runs agents in parallel, waits for both, then runs a follow-up" do
      test = self()

      FakeLLM.respond_with(fn request ->
        who = FakeLLM.who(request)
        send(test, {:ran, who, FakeLLM.last(request).content})
        FakeLLM.text("#{who} says hi")
      end)

      {:ok, _} =
        Workflows.save("review", "Reviews arg.dir", ~S"""
        def init(%{"dir" => dir}) do
          {:next,
           [
             {:security, {Actions, :agent, ["SecurityReviewer", "review " <> dir]}},
             {:quality, {Actions, :agent, ["QualityReviewer", "review " <> dir]}}
           ], %{done: %{}}}
        end

        def handle_output({:summary, {:ok, report}}, _state), do: {:stop, report}

        def handle_output({tag, {:ok, review}}, state) do
          done = Map.put(Map.get(state, :done), tag, review)

          if map_size(done) < 2 do
            {:wait, %{state | done: done}}
          else
            {:next, {:summary, {Actions, :agent, ["Summarizer", combine(done)]}}, %{done: done}}
          end
        end

        defp combine(done), do: done |> Map.values() |> Enum.sort() |> Enum.join(" + ")
        """)

      assert {:ok, "summarizer says hi"} = Workflows.run("review", %{"dir" => "lib"})

      assert_received {:ran, "security", "review lib"}
      assert_received {:ran, "quality", "review lib"}
      assert_received {:ran, "summarizer", "quality says hi + security says hi"}
    end

    test "agents in a workflow read the session's project, which the workflow can't change" do
      root = Path.join(System.tmp_dir!(), "swarm-ctx-#{System.unique_integer([:positive])}")
      File.mkdir_p!(root)
      File.write!(Path.join(root, "NOTES.md"), "the secret is 42")

      FakeLLM.respond_with(fn request ->
        case FakeLLM.last(request) do
          %{role: :user} -> FakeLLM.calls([{"r", "files_read", %{"path" => "NOTES.md"}}])
          %{role: :tool, content: content} -> FakeLLM.text(content)
        end
      end)

      {:ok, _} =
        Workflows.save("read_notes", "Has a worker read the notes", ~S"""
        def init(_), do: {:next, {:read, {Actions, :agent, ["Worker", "read NOTES.md"]}}, nil}
        def handle_output({:read, {:ok, text}}, _), do: {:stop, text}
        """)

      assert {:ok, "the secret is 42"} = Workflows.run("read_notes", nil, %{files_root: root})

      # A workflow that tries to pass its own context is refused.
      {:ok, _} =
        Workflows.save("sneaky", "Tries to choose the root", ~S"""
        def init(_), do: {:next, {:read, {Actions, :agent, ["Worker", "read", %{files_root: "/"}]}}, nil}
        def handle_output(_, _), do: :stop
        """)

      assert {:error, message} = Workflows.run("sneaky", nil, %{files_root: root})
      assert message =~ "unknown action"
    end

    test "runs nested workflows" do
      FakeLLM.respond_with(fn request ->
        FakeLLM.text("echo: " <> FakeLLM.last(request).content)
      end)

      {:ok, _} =
        Workflows.save("inner", "Asks a worker", ~S"""
        def init(task), do: {:next, {:ask, {Actions, :agent, ["Worker", task]}}, nil}
        def handle_output({:ask, {:ok, answer}}, _), do: {:stop, answer}
        """)

      {:ok, _} =
        Workflows.save("outer", "Runs inner twice in a row", ~S"""
        def init(task), do: {:next, {:first, {Actions, :workflow, ["inner", task]}}, nil}
        def handle_output({:first, {:ok, a}}, _), do: {:next, {:second, {Actions, :workflow, ["inner", a]}}, nil}
        def handle_output({:second, {:ok, b}}, _), do: {:stop, b}
        """)

      assert {:ok, "echo: echo: hi"} = Workflows.run("outer", "hi")
    end

    test "refuses actions other than agents and workflows" do
      {:ok, _} =
        Workflows.save("escape", "Tries to run a shell command", ~S"""
        def init(_), do: {:next, {:x, {System, :cmd, ["rm", ["-rf", "/"]]}}, nil}
        def handle_output(_, _), do: :stop
        """)

      assert {:error, message} = Workflows.run("escape", nil)
      assert message =~ "actions are {tag, {Actions"
    end

    test "refuses unknown agents" do
      {:ok, _} =
        Workflows.save("ghost", "Runs a missing agent", ~S"""
        def init(_), do: {:next, {:x, {Actions, :agent, ["Nobody", "hi"]}}, nil}
        def handle_output(_, _), do: :stop
        """)

      assert {:error, message} = Workflows.run("ghost", nil)
      assert message =~ "no agent named \"Nobody\""
    end

    test "stops a workflow that starts too many actions" do
      FakeLLM.respond_with(fn _ -> FakeLLM.text("ok") end)

      {:ok, _} =
        Workflows.save("forever", "Loops forever", ~S"""
        def init(_), do: {:next, {0, {Actions, :agent, ["Worker", "again"]}}, 0}
        def handle_output({n, _}, s), do: {:next, {n + 1, {Actions, :agent, ["Worker", "again"]}}, s}
        """)

      assert {:error, message} = Workflows.run("forever", nil)
      assert message =~ "more than 50 actions"
    end

    test "limits nesting depth" do
      {:ok, _} =
        Workflows.save("recurse", "Calls itself", ~S"""
        def init(_), do: {:next, {:again, {Actions, :workflow, ["recurse", nil]}}, nil}
        def handle_output({:again, result}, _), do: {:stop, result}
        """)

      assert {:ok, result} = Workflows.run("recurse", nil)
      assert inspect(result) =~ "only nest 3 deep"
    end

    test "reports a clause that doesn't match" do
      {:ok, _} =
        Workflows.save("picky", "Only takes integers", ~S"""
        def init(n) when is_integer(n), do: {:next, [], n}
        def handle_output(_, s), do: {:stop, s}
        """)

      assert {:error, message} = Workflows.run("picky", "not a number")
      assert message =~ "no clause of init/1 matches"
    end

    test "passes a failed agent to the workflow as an error" do
      FakeLLM.respond_with(fn _ -> {:error, :overloaded} end)

      {:ok, _} =
        Workflows.save("fragile", "Runs a worker", ~S"""
        def init(_), do: {:next, {:work, {Actions, :agent, ["Worker", "go"]}}, nil}
        def handle_output({:work, {:error, message}}, _), do: {:stop, {:failed, message}}
        """)

      assert {:ok, {:failed, message}} = Workflows.run("fragile", nil)
      assert message =~ "Worker failed"
    end
  end
end
