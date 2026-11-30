defmodule Swarm.FakeMCPHTTP do
  @moduledoc false
  # A minimal Streamable HTTP MCP server, for tests. Requires the
  # `authorization: Bearer secret` header. Tools: echo.

  import Plug.Conn

  def init(opts), do: opts

  def call(%{method: "POST"} = conn, _opts) do
    {:ok, body, conn} = read_body(conn)
    message = Jason.decode!(body)

    cond do
      get_req_header(conn, "authorization") != ["Bearer secret"] ->
        send_resp(conn, 401, "")

      not Map.has_key?(message, "id") ->
        send_resp(conn, 202, "")

      true ->
        conn
        |> put_resp_content_type("application/json")
        |> put_resp_header("mcp-session-id", "fake-session")
        |> send_resp(
          200,
          Jason.encode!(%{jsonrpc: "2.0", id: message["id"], result: result(message)})
        )
    end
  end

  def call(conn, _opts), do: send_resp(conn, 405, "")

  defp result(%{"method" => "initialize", "params" => params}) do
    %{
      protocolVersion: params["protocolVersion"],
      capabilities: %{tools: %{}},
      serverInfo: %{name: "fake-http", version: "1"}
    }
  end

  defp result(%{"method" => "tools/list"}) do
    %{
      tools: [
        %{
          name: "echo",
          description: "Echo",
          inputSchema: %{type: "object", properties: %{text: %{type: "string"}}}
        }
      ]
    }
  end

  defp result(%{"method" => "tools/call", "params" => %{"arguments" => args}}) do
    %{content: [%{type: "text", text: "http echo: " <> (args["text"] || "")}]}
  end

  defp result(_message), do: %{}
end
