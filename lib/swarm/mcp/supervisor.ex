defmodule Swarm.MCP.Supervisor do
  @moduledoc false
  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Supervisor.init(
      [
        # Anubis's HTTP transport sends requests through this pool.
        {Finch, name: Anubis.Finch},
        {Registry, keys: :unique, name: Swarm.MCP.Registry},
        {DynamicSupervisor, name: Swarm.MCP.ClientSupervisor, strategy: :one_for_one}
      ],
      strategy: :rest_for_one
    )
  end
end
