defmodule Swarm.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        SwarmWeb.Telemetry,
        Swarm.Repo,
        {DNSCluster, query: Application.get_env(:swarm, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Swarm.PubSub},
        Swarm.MCP.Supervisor,
        Sluice,
        Sluice.AI,
        Swarm.Sessions.Supervisor,
        SwarmWeb.Endpoint
      ] ++ boot()

    Supervisor.start_link(children, strategy: :one_for_one, name: Swarm.Supervisor)
  end

  # Creates the default profiles and resumes sessions that were running when
  # the app stopped. Off in tests, which set up their own data.
  defp boot do
    if Application.get_env(:swarm, :boot, true),
      do: [Supervisor.child_spec({Task, &Swarm.boot/0}, id: :boot), Swarm.Triggers.Scheduler],
      else: []
  end

  @impl true
  def config_change(changed, _new, removed) do
    SwarmWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
