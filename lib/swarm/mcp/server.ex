defmodule Swarm.MCP.Server do
  @moduledoc """
  An MCP server agents can use: local (`stdio`, a command) or remote
  (`http`, a Streamable HTTP URL). `env` and `headers` hold credentials;
  they're only used to connect, never shown to agents or recorded in the
  journal.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "mcp_servers" do
    field :name, :string
    field :transport, :string
    field :command, :string
    field :args, Swarm.JSON, default: []
    field :env, Swarm.JSON, default: %{}, redact: true
    field :url, :string
    field :headers, Swarm.JSON, default: %{}, redact: true
    field :enabled, :boolean, default: true
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(server, attrs) do
    server
    |> cast(attrs, [:name, :transport, :command, :args, :env, :url, :headers, :enabled],
      empty_values: []
    )
    |> validate_required([:name, :transport])
    |> validate_format(:name, ~r/^[a-z][a-z0-9_]{0,31}$/,
      message: "use lowercase letters, digits and _ (it prefixes the server's tool names)"
    )
    |> validate_inclusion(:transport, ~w(stdio http))
    |> validate_transport()
    |> unique_constraint(:name)
  end

  defp validate_transport(changeset) do
    case get_field(changeset, :transport) do
      "stdio" -> validate_required(changeset, [:command])
      "http" -> changeset |> validate_required([:url]) |> validate_format(:url, ~r{^https?://})
      _ -> changeset
    end
  end
end
