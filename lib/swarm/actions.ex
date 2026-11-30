defmodule Swarm.Actions do
  @moduledoc """
  What an agent-written workflow can do. `Swarm.AgentWorkflow` only runs
  actions that call these, and adds the session context itself.
  """

  @doc """
  Runs agent `name` (see `Swarm.Agents`) on `task` as a child of the
  workflow. Returns `{:ok, answer}` or `{:error, reason}`.
  """
  def agent(name, task, context), do: Swarm.Agents.run(name, task, context)

  @doc "Runs a nested workflow as a child of this one."
  def workflow(name, arg, context, depth), do: Swarm.Workflows.run(name, arg, context, depth)
end
