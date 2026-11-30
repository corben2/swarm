defmodule SwarmWeb.Plugs.APIAuth do
  @moduledoc """
  Requires `Authorization: Bearer <SWARM_API_TOKEN>`. The API is off (404)
  when no token is configured.
  """

  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    case Application.get_env(:swarm, :api_token) do
      token when is_binary(token) and token != "" ->
        with ["Bearer " <> given] <- get_req_header(conn, "authorization"),
             true <- Plug.Crypto.secure_compare(given, token) do
          conn
        else
          _ -> conn |> send_json(401, %{error: "unauthorized"}) |> halt()
        end

      _ ->
        conn
        |> send_json(404, %{error: "the API is off; set SWARM_API_TOKEN to turn it on"})
        |> halt()
    end
  end

  defp send_json(conn, status, body) do
    conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(body))
  end
end
