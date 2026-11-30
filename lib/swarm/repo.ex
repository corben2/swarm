defmodule Swarm.Repo do
  use Ecto.Repo,
    otp_app: :swarm,
    adapter: Application.compile_env(:swarm, :repo_adapter, Ecto.Adapters.Postgres)
end
