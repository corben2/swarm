defmodule Swarm.Workflows do
  @moduledoc """
  Sluice workflows written by agents.

  An agent saves a workflow as Elixir `def` clauses (see
  `Swarm.Workflows.Compiler`). It's compiled and checked when it's saved, then
  run by `Swarm.AgentWorkflow`, a host Sluice that evaluates the agent's
  `init/1` and `handle_output/2` in `Swarm.Sandbox` and runs the actions
  they return. Actions are limited to running agents and other workflows.

  Every run happens under a session `context` (for example the project
  root). Workflows pass it to the agents they run; they can't change it.

  Workflows are stored in the database, with every saved version kept.
  """

  import Ecto.Query

  alias Swarm.Repo
  alias Swarm.Workflows.{Compiler, Version, Workflow}

  @name_format ~r/^[a-z][a-z0-9_]{0,63}$/
  @max_workflows 200
  @max_depth 3

  @type workflow() :: %{
          name: String.t(),
          description: String.t(),
          source: String.t(),
          code: String.t()
        }

  @doc "The deepest a workflow may nest other workflows."
  def max_depth, do: @max_depth

  @doc "How to write a workflow. Part of the lead's system prompt."
  def guide do
    """
    ## Writing workflows

    A workflow is a Sluice: Elixir `def` clauses, without `defmodule`.

      - `def init(arg)` returns `{:next, action_or_actions, state}`.
      - `def handle_output({tag, output}, state)` is called once per finished action, and
        returns `{:next, actions, state}`, `{:wait, state}` (to wait for other running
        actions), `{:stop, result}` or `:stop`.
      - `defp` helpers, pattern matching, guards and pipes are fine.

    An action is `{tag, {Actions, function, args}}`. Tags must be unique among running
    actions. A list of actions runs in parallel. The functions:

      - `{Actions, :agent, [agent_name, task]}` runs an agent (see list_agents) on a task.
        Output: `{:ok, answer}` or `{:error, message}`.
      - `{Actions, :workflow, [workflow_name, arg]}` runs another workflow.
        Output: `{:ok, result}` or `{:error, message}`.

    If an action crashes, its output is `{:exception, message}`. Agents work in this session's
    project automatically.

    The code runs in a sandbox: Enum, Map, String, List and the like, but no processes or IO,
    and fields are read with `Map.get(map, key)` (`map.key` isn't allowed). The arg arrives
    with string keys. A run can start at most 50 actions.

    Example: review a directory with two reviewers in parallel, then summarize.

        def init(%{"dir" => dir}) do
          task = "Review the code under " <> dir
          {:next,
           [
             {:security, {Actions, :agent, ["SecurityReviewer", task]}},
             {:quality, {Actions, :agent, ["QualityReviewer", task]}}
           ], %{done: %{}}}
        end

        def handle_output({:summary, {:ok, report}}, _state), do: {:stop, report}

        def handle_output({tag, output}, state) do
          done = Map.put(Map.get(state, :done), tag, output)

          if map_size(done) < 2 do
            {:wait, %{state | done: done}}
          else
            {:next, {:summary, {Actions, :agent, ["Summarizer", summary_task(done)]}}, %{done: done}}
          end
        end

        defp summary_task(done), do: "Combine these reviews into one report: " <> inspect(done)
    """
  end

  @doc "Every workflow's name and description."
  def list do
    Repo.all(
      from w in Workflow, order_by: w.name, select: %{name: w.name, description: w.description}
    )
  end

  @doc "Every workflow, with its source and version, for the UI."
  def list_full, do: Repo.all(from w in Workflow, order_by: w.name)

  @doc "A workflow's earlier versions, newest first."
  def versions(name) do
    Repo.all(
      from v in Version,
        join: w in assoc(v, :workflow),
        where: w.name == ^name,
        order_by: [desc: v.version]
    )
  end

  @doc """
  A workflow, as plain data: name, description, source, compiled code and
  version. (It's passed to the workflow host, which records it in the
  journal.)
  """
  @spec get(String.t()) :: {:ok, workflow()} | {:error, String.t()}
  def get(name) do
    case Repo.get_by(Workflow, name: name) do
      nil -> {:error, "no workflow named #{inspect(name)}"}
      wf -> {:ok, Map.take(wf, [:name, :description, :source, :code, :version])}
    end
  end

  @doc """
  Compiles, checks and saves a workflow. Saving over an existing name makes
  a new version and keeps the old one.
  """
  @spec save(String.t(), String.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def save(name, description, source)
      when is_binary(name) and is_binary(description) and is_binary(source) do
    with :ok <- check_name(name),
         :ok <- check_description(description),
         {:ok, code} <- Compiler.compile(source) do
      Repo.transaction(fn ->
        case Repo.get_by(Workflow, name: name) do
          nil ->
            if Repo.aggregate(Workflow, :count) >= @max_workflows do
              Repo.rollback("the workflow library is full (#{@max_workflows} workflows)")
            end

            wf =
              Repo.insert!(%Workflow{
                name: name,
                description: description,
                source: source,
                code: code
              })

            Repo.insert!(%Version{workflow_id: wf.id, version: 1, source: source})

          wf ->
            version = wf.version + 1

            wf
            |> Ecto.Changeset.change(
              description: description,
              source: source,
              code: code,
              version: version
            )
            |> Repo.update!()

            Repo.insert!(%Version{workflow_id: wf.id, version: version, source: source})
        end

        name
      end)
    end
  end

  def save(_name, _description, _source),
    do: {:error, "name, description and source must all be strings"}

  @doc "Deletes a workflow and its versions."
  def delete(name) do
    case Repo.get_by(Workflow, name: name) do
      nil -> {:error, "no workflow named #{inspect(name)}"}
      wf -> with {:ok, _} <- Repo.delete(wf), do: :ok
    end
  end

  @doc """
  Runs a workflow with `arg` and waits for its result.

  Called from inside a running workflow or agent's action, the run becomes
  its child: it's listed under it, stops if it's cancelled, and is resumed
  rather than started again if the parent resumes. `depth` counts how deeply
  this run is nested inside other workflows.
  """
  @spec run(String.t(), any(), map(), non_neg_integer()) :: {:ok, any()} | {:error, String.t()}
  def run(name, arg, context \\ %{}, depth \\ 0)

  def run(_name, _arg, _context, depth) when depth > @max_depth,
    do: {:error, "workflows can only nest #{@max_depth} deep"}

  def run(name, arg, context, depth) do
    with {:ok, wf} <- get(name) do
      Swarm.AgentWorkflow
      |> Sluice.run({wf, arg, context, depth}, Swarm.child_opts(owner: true))
      |> result(name)
    end
  end

  @doc """
  Starts a workflow in the background and returns its id. Started from
  inside an action, it's a child of that action's workflow, like `run/4`'s,
  but it keeps running after the action returns.
  """
  @spec start(String.t(), any(), map()) :: {:ok, Sluice.id()} | {:error, String.t()}
  def start(name, arg, context \\ %{}) do
    with {:ok, wf} <- get(name) do
      case Sluice.start(
             Swarm.AgentWorkflow,
             {wf, arg, context, 0},
             Swarm.child_opts(owner: false)
           ) do
        {:ok, id} -> {:ok, id}
        {:error, reason} -> {:error, "#{name}: #{inspect(reason)}"}
      end
    end
  end

  @doc "Turns what a workflow run returned into `{:ok, result}` or `{:error, message}`."
  def result({:ok, {:result, result}}, _name), do: {:ok, result}
  def result({:ok, {:workflow_error, message}}, name), do: {:error, "#{name}: #{message}"}
  def result({:error, {:workflow_error, message}}, name), do: {:error, "#{name}: #{message}"}
  def result({:error, reason}, name), do: {:error, "#{name}: #{inspect(reason)}"}

  defp check_name(name) do
    if Regex.match?(@name_format, name),
      do: :ok,
      else: {:error, "workflow names are snake_case, like \"review_and_fix\""}
  end

  defp check_description(""),
    do: {:error, "describe what the workflow does and what arg it takes"}

  defp check_description(_description), do: :ok
end
