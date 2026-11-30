defmodule Swarm.AgentWorkflow do
  @moduledoc """
  The host Sluice that runs an agent-written workflow.

  Each callback (`init/1`, `handle_output/2`) is evaluated in
  `Swarm.Sandbox`. Their return values are checked here before Sluice acts
  on them: every action must run an agent or another workflow, and a run can
  start at most 50 actions, so a workflow that loops can't spend tokens
  forever.

  Everything with side effects happens here, on the host, as ordinary Sluice
  actions, with the session context added by the host. The agent's code only
  decides what to do next.
  """

  @behaviour Sluice

  alias Swarm.Workflows.Compiler

  @timeout 10_000
  @max_actions 50

  @impl Sluice
  def init({wf, arg, context, depth}) do
    state = %{wf: wf, context: context, depth: depth, user_state: nil, actions_started: 0}

    case call(state, :init, [arg]) do
      {:ok, {:next, _actions, _user_state} = next} ->
        case next(next, state) do
          {:next, _, _} = ok -> ok
          {:stop, {:workflow_error, _} = error} -> {:stop, error}
        end

      {:ok, other} ->
        {:stop,
         {:workflow_error, "init/1 must return {:next, actions, state}, got: #{short(other)}"}}

      {:error, message} ->
        {:stop, {:workflow_error, "init/1 failed: #{message}"}}
    end
  end

  @impl Sluice
  def handle_output({tag, output}, state) do
    case call(state, :handle_output, [{tag, plain(output)}, state.user_state]) do
      {:ok, {:next, _actions, _user_state} = next} -> next(next, state)
      {:ok, {:wait, user_state}} -> {:wait, %{state | user_state: user_state}}
      {:ok, :stop} -> {:stop, {:result, nil}}
      {:ok, {:stop, result}} -> {:stop, {:result, result}}
      {:ok, other} -> {:stop, {:workflow_error, "handle_output/2 returned #{short(other)}"}}
      {:error, message} -> {:stop, {:workflow_error, "handle_output/2 failed: #{message}"}}
    end
  end

  defp call(state, callback, args) do
    Swarm.Sandbox.run(state.wf.code, Compiler.bindings(callback, args), @timeout)
  end

  defp next({:next, actions, user_state}, state) do
    actions = List.wrap(actions)

    with {:ok, actions} <- check_actions(actions, state),
         :ok <- check_budget(length(actions), state) do
      {:next, actions,
       %{state | user_state: user_state, actions_started: state.actions_started + length(actions)}}
    else
      {:error, message} -> {:stop, {:workflow_error, message}}
    end
  end

  defp check_budget(count, %{actions_started: started}) when started + count <= @max_actions,
    do: :ok

  defp check_budget(_count, _state),
    do: {:error, "the workflow tried to start more than #{@max_actions} actions"}

  defp check_actions(actions, state) do
    Enum.reduce_while(actions, {:ok, []}, fn action, {:ok, acc} ->
      case check_action(action, state) do
        {:ok, action} -> {:cont, {:ok, [action | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, actions} -> {:ok, Enum.reverse(actions)}
      error -> error
    end
  end

  # The only calls a workflow may make. The agent can write `Swarm.Actions`
  # or just `Actions`. The host adds the session context and nesting depth,
  # so the workflow can't choose them.
  defp check_action({tag, {module, function, args}}, state)
       when module in [Swarm.Actions, Actions] and is_list(args) do
    case {function, args} do
      {:agent, [name, task]} when is_binary(name) and is_binary(task) ->
        with :ok <- Swarm.Agents.check(name),
             do: {:ok, {tag, {Swarm.Actions, :agent, [name, task, state.context]}}}

      {:workflow, [name, arg]} when is_binary(name) ->
        {:ok, {tag, {Swarm.Actions, :workflow, [name, arg, state.context, state.depth + 1]}}}

      _ ->
        {:error, "unknown action #{inspect(module)}.#{function}/#{length(args)}"}
    end
  end

  defp check_action(action, _state) do
    {:error, "actions are {tag, {Actions, :agent | :workflow, args}}, got: #{short(action)}"}
  end

  # Outputs go back into the sandbox, so turn exceptions and stacktraces into
  # plain text first.
  defp plain({:exception, {exception, _stacktrace}}) when is_exception(exception),
    do: {:exception, Exception.message(exception)}

  defp plain({:exception, reason}), do: {:exception, inspect(reason)}
  defp plain(output), do: output

  defp short(term), do: inspect(term, limit: 8, printable_limit: 200)
end
