defmodule Swarm.MixProject do
  use Mix.Project

  def project do
    [
      app: :swarm,
      version: "0.1.0",
      elixir: "~> 1.20",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger],
      mod: {Swarm.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # Only for its Elixir sandbox; see Swarm.Sandbox.
      {:legion, "~> 0.7"},
      {:sluice, path: "../sluice"},
      {:sluice_ai, path: "../sluice_ai"}
    ]
  end
end
