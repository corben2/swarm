defmodule Swarm.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      Swarm.Agents,
      Swarm.Workflows,
      Sluice,
      Sluice.AI
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Swarm.Supervisor)
  end
end
