defmodule Swarm.Sessions.Supervisor do
  @moduledoc false
  use Supervisor

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Supervisor.init(
      [
        {Registry, keys: :unique, name: Swarm.Sessions.Registry},
        {DynamicSupervisor, name: Swarm.Sessions.TrackerSupervisor, strategy: :one_for_one}
      ],
      strategy: :rest_for_one
    )
  end
end
