defmodule Swarm do
  @moduledoc """
  An agent orchestrator built on Sluice.

  You configure agents as profiles (`Swarm.Profiles`). A session
  (`Swarm.Sessions`) runs a profile as the root of a tree of Sluice
  workflows; started from the UI, the API, a webhook or a schedule
  (`Swarm.Triggers`). A profile that may delegate hands tasks to other
  agents; one that may write workflows codifies processes as Sluices
  (`Swarm.Workflows`) and runs them. Sub-agents get only their task and
  their own profile, so a sub-agent whose profile allows it can start its
  own swarm.
  """

  @doc false
  # Run once the app has started.
  def boot do
    Swarm.Profiles.ensure_defaults()
    Swarm.Sessions.resume_all()
    :ok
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
