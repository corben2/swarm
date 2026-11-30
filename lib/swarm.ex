defmodule Swarm do
  @moduledoc """
  A swarm of agents built on Sluice.

  A session is a chat with the lead agent (`Swarm.Lead`). The lead hands
  tasks to agents, writes workflows (Sluices) that codify repeatable
  processes, and runs them. Agents, workflows and the sub-agents and
  sub-workflows they start form one tree of Sluice workflows: every step is
  an event, the whole tree can be cancelled, and with a journal it survives
  restarts.

      {:ok, id} = Swarm.start_session("Review this project", root: "/path/to/project")
      Swarm.send(id, "Focus on the auth code")
      Swarm.tree(id)
      Swarm.finish(id)

  The session's `:root` is the project the agents' Files tool can read. It
  comes from here, never from a model.
  """

  @doc """
  Starts a session with the lead agent.

  ## Options

    * `:root` - the project agents can read. Required.
    * `:id` - the session's id.
  """
  def start_session(input, opts) do
    root = opts |> Keyword.fetch!(:root) |> Path.expand()
    config = Swarm.Lead.config(%{files_root: root})
    sluice_opts = Keyword.take(opts, [:id, :subscribe])
    Sluice.AI.start(Sluice.AI.DynamicAgent, %{config: config, input: input}, sluice_opts)
  end

  @doc "Sends the person's next message to the lead."
  def send(id, message), do: Sluice.AI.send_input(id, message)

  @doc "Ends a session the next time the lead waits for input."
  def finish(id), do: Sluice.AI.finish(id)

  @doc "Waits for a session to end and returns the lead's result."
  def await(id, timeout \\ :infinity), do: Sluice.AI.await(id, timeout)

  @doc "Cancels a session and everything running under it."
  def cancel(id), do: Sluice.cancel(id)

  @doc """
  The workflows running under `id`, nested:
  `%{id:, module:, children: [...]}`. For a UI.
  """
  def tree(id) do
    %{id: id, module: module_of(id), children: Enum.map(Sluice.children(id), &tree(&1.id))}
  end

  defp module_of(id) do
    case Sluice.status(id) do
      {:ok, %{module: module}} -> module
      _ -> nil
    end
  end

  @doc "Whether workflow `id` is `ancestor` or runs somewhere under it."
  def descendant?(_id, nil), do: false
  def descendant?(id, id), do: true

  def descendant?(id, ancestor) do
    case Sluice.status(id) do
      {:ok, %{parent: nil}} -> false
      {:ok, %{parent: parent}} -> descendant?(parent, ancestor)
      {:error, :not_found} -> false
    end
  end

  @doc false
  # Options for running a workflow or agent from inside an action, so it
  # becomes a child of the action's workflow: listed under it, cancelled with
  # it, and resumed (not started again) when it resumes. `owner: true` also
  # stops the child if the action stops, for runs the action waits on.
  def child_opts(owner: owner?) do
    case Sluice.workflow_id() do
      nil ->
        []

      parent ->
        opts = [id: Sluice.action_id(), parent: parent]
        if owner?, do: [{:owner, self()} | opts], else: opts
    end
  end
end
