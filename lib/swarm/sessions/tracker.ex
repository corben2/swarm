defmodule Swarm.Sessions.Tracker do
  @moduledoc """
  Follows one session's tree of workflows and keeps the database and UI up
  to date: the session's status, the chat (the root agent's answers, and
  which of the person's messages it has read), and token use across every
  agent in the tree, with a session-wide budget.

  It starts or resumes the session's root workflow itself, already
  subscribed, so it can't miss events, and subscribes to each workflow that
  starts under it.
  """

  use GenServer, restart: :transient

  require Logger

  alias Swarm.Sessions

  def start(id, mode) do
    DynamicSupervisor.start_child(Swarm.Sessions.TrackerSupervisor, {__MODULE__, {id, mode}})
  end

  def start_link({id, mode}) do
    GenServer.start_link(__MODULE__, {id, mode},
      name: {:via, Registry, {Swarm.Sessions.Registry, id}}
    )
  end

  @impl true
  def init({id, mode}) do
    state = %{
      id: id,
      nodes: MapSet.new(),
      tokens: current_tokens(id),
      status: nil,
      over_budget: false,
      root_ref: nil
    }

    case attach(id, mode) do
      :ok ->
        state = state |> monitor_root() |> subscribe_tree(id)
        if mode == :resume, do: after_resume(state), else: {:ok, state}

      {:finished, result} ->
        finish(state, result)
        :ignore

      {:error, reason} ->
        if mode == :resume do
          Sessions.set(id, status: "failed", result: "couldn't resume: #{inspect(reason)}")
          :ignore
        else
          {:stop, reason}
        end
    end
  end

  # Starting an id that's already running (this tracker restarted) or that
  # has a journal (the app restarted) attaches to it instead.
  defp attach(id, {:start, arg}) do
    case Sluice.start(Sluice.AI.DynamicAgent, arg, id: id, subscribe: :all) do
      {:ok, ^id} -> :ok
      {:error, :already_started} -> subscribe(id)
      {:error, {:already_finished, result}} -> {:finished, result}
      {:error, reason} -> {:error, reason}
    end
  end

  defp attach(id, :resume) do
    case Sluice.resume(id, subscribe: :all) do
      {:ok, ^id} -> :ok
      {:error, :already_started} -> subscribe(id)
      {:error, {:already_finished, result}} -> {:finished, result}
      {:error, reason} -> {:error, reason}
    end
  end

  defp monitor_root(state) do
    case Enum.find(Sluice.list(), &(&1.id == state.id)) do
      %{pid: pid} -> %{state | root_ref: Process.monitor(pid)}
      nil -> state
    end
  end

  defp subscribe(id) do
    case Sluice.subscribe(id) do
      :ok -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # After a restart: resume workflows that were started in the background
  # under this session (sub-workflows the session waited on resume through
  # their parents), and redeliver messages the agent hadn't read.
  defp after_resume(state) do
    state = resume_background(state)
    for text <- Sessions.undelivered(state.id), do: Sluice.AI.send_input(state.id, text)
    {:ok, state}
  end

  defp resume_background(state) do
    with journal when journal != nil <- Sluice.Journal.resolve([]),
         {:ok, incomplete} <- Sluice.Journal.incomplete(journal) do
      Enum.reduce(incomplete, state, fn %{id: child, parent: parent}, state ->
        if parent != nil and MapSet.member?(state.nodes, parent) and
             not MapSet.member?(state.nodes, child) do
          case Sluice.resume(child) do
            {:ok, _} -> subscribe_tree(state, child)
            _ -> state
          end
        else
          state
        end
      end)
    else
      _ -> state
    end
  end

  # Subscribes to `node` and everything already running under it.
  defp subscribe_tree(state, node) do
    state =
      if node == state.id or Sluice.subscribe(node) == :ok,
        do: %{state | nodes: MapSet.put(state.nodes, node)},
        else: state

    Enum.reduce(Sluice.children(node), state, fn %{id: child}, state ->
      if MapSet.member?(state.nodes, child), do: state, else: subscribe_tree(state, child)
    end)
  end

  # If the root crashes without reporting that it stopped, resume it from
  # the journal rather than leave the session dead until the next restart.
  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, %{root_ref: ref} = state) do
    Logger.warning("session #{state.id} crashed (#{inspect(reason)}); resuming it")

    case attach(state.id, :resume) do
      :ok ->
        state = %{state | nodes: MapSet.new()} |> monitor_root() |> subscribe_tree(state.id)
        {:ok, state} = after_resume(state)
        {:noreply, state}

      {:finished, result} ->
        finish(state, result)
        {:stop, :normal, state}

      {:error, error} ->
        Sessions.set(state.id,
          status: "failed",
          result: "crashed and couldn't resume: #{inspect(error)}"
        )

        {:stop, :normal, state}
    end
  end

  def handle_info({:sluice, node, event}, state) do
    Sessions.broadcast(state.id, {:event, node, event})
    handle_event(node, event, state)
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp handle_event(_node, {:child_started, child, _module}, state) do
    {:noreply,
     if(MapSet.member?(state.nodes, child), do: state, else: subscribe_tree(state, child))}
  end

  defp handle_event(node, {:action_finished, {:llm, _turn, _attempt}, {:ok, response}}, state) do
    if node == state.id and is_binary(response.text) and String.trim(response.text) != "" do
      Sessions.add_message(state.id, "assistant", response.text)
    end

    tokens = state.tokens + response.usage.input + response.usage.output
    Sessions.set(state.id, tokens: tokens)
    state = %{state | tokens: tokens}

    if tokens > budget() and not state.over_budget do
      Logger.warning("session #{state.id} went over its token budget; cancelling it")
      _ = Sluice.cancel(state.id)
      {:noreply, %{state | over_budget: true}}
    else
      {:noreply, state}
    end
  end

  defp handle_event(id, {:action_started, {:input, _}, _call}, %{id: id} = state),
    do: {:noreply, set_status(state, "waiting")}

  defp handle_event(id, {:action_started, {:llm, _, _}, _call}, %{id: id} = state),
    do: {:noreply, set_status(state, "running")}

  defp handle_event(id, {:action_finished, {:input, _}, {:ok, text}}, %{id: id} = state)
       when is_binary(text) do
    Sessions.mark_delivered(id)
    {:noreply, state}
  end

  defp handle_event(id, {:stopped, result}, %{id: id} = state) do
    if state.root_ref, do: Process.demonitor(state.root_ref, [:flush])

    case result do
      # The app is shutting down: the session isn't over, it resumes on boot.
      {:error, reason} when reason in [:shutdown, :owner_down] ->
        {:stop, :normal, state}

      result ->
        finish(state, result)
        {:stop, :normal, state}
    end
  end

  defp handle_event(_node, {:stopped, _result}, state), do: {:noreply, state}
  defp handle_event(_node, _event, state), do: {:noreply, state}

  defp finish(state, result) do
    {status, text} =
      case result do
        {:ok, %{text: text}} -> {"finished", text}
        {:ok, {:error, reason}} -> {"failed", reason_text(reason)}
        {:error, :cancelled} -> {if(state.over_budget, do: "over_budget", else: "cancelled"), nil}
        {:error, reason} -> {"failed", reason_text(reason)}
        other -> {"finished", inspect(other)}
      end

    Sessions.set(state.id, status: status, result: text)
    Sessions.broadcast(state.id, {:finished, status})
  end

  defp reason_text({:llm, message}) when is_binary(message),
    do: "The model call failed: " <> message

  defp reason_text({:llm, {exception, _stack}}) when is_exception(exception),
    do: "The model call failed: " <> Exception.message(exception)

  defp reason_text({:llm, reason}), do: "The model call failed: " <> inspect(reason)
  defp reason_text(reason) when is_binary(reason), do: reason
  defp reason_text(reason), do: inspect(reason)

  defp set_status(%{status: status} = state, status), do: state

  defp set_status(state, status) do
    Sessions.set(state.id, status: status)
    %{state | status: status}
  end

  defp current_tokens(id) do
    case Sessions.get(id) do
      nil -> 0
      session -> session.tokens
    end
  end

  # Tokens a whole session may use, across all its agents.
  defp budget, do: Application.get_env(:swarm, :session_max_tokens, 2_000_000)
end
