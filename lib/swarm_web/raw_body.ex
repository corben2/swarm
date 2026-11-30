defmodule SwarmWeb.RawBody do
  @moduledoc false
  # Keeps webhook request bodies as sent (in conn.assigns.raw_body), so
  # their signatures can be checked after the body is parsed.

  def read_body(%Plug.Conn{path_info: ["hooks" | _]} = conn, opts) do
    with {:ok, body, conn} <- Plug.Conn.read_body(conn, opts) do
      raw = (conn.assigns[:raw_body] || "") <> body
      {:ok, body, Plug.Conn.assign(conn, :raw_body, raw)}
    end
  end

  def read_body(conn, opts), do: Plug.Conn.read_body(conn, opts)
end
