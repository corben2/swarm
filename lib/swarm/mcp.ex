defmodule Swarm.MCP do
  @moduledoc """
  MCP servers' tools, for agents.

  Servers are configured in the UI (`Swarm.MCP.Server`). A profile lists
  the servers it may use; when an agent of that profile runs, each server's
  tools are added as `<server>__<tool>`. Clients connect on first use and
  stay connected; changing a server reconnects it.

  An agent's config only holds a server's name and tool names, so
  credentials stay out of the journal and the model's context.
  """

  import Ecto.Query
  require Logger

  alias Swarm.MCP.Server
  alias Swarm.Repo

  @protocol_version "2025-06-18"
  @connect_timeout :timer.seconds(15)
  @call_timeout :timer.minutes(2)

  ## Configuration

  def list, do: Repo.all(from s in Server, order_by: s.name)
  def get(id), do: Repo.get(Server, id)
  def get_by_name(name), do: Repo.get_by(Server, name: name)
  def change(server \\ %Server{}, attrs \\ %{}), do: Server.changeset(server, attrs)

  def create(attrs), do: %Server{} |> Server.changeset(attrs) |> Repo.insert()

  def update(server, attrs) do
    with {:ok, server} <- server |> Server.changeset(attrs) |> Repo.update() do
      disconnect(server.name)
      {:ok, server}
    end
  end

  def delete(server) do
    disconnect(server.name)
    Repo.delete(server)
  end

  ## Tools

  @doc """
  The tools of the named servers, as `Sluice.AI` data tools. A server that
  can't be reached is skipped (and logged), so one broken server doesn't
  stop an agent from running.
  """
  def tools(server_names) do
    Enum.flat_map(server_names, fn name ->
      case list_tools(name) do
        {:ok, tools} ->
          for tool <- tools do
            %{
              name: tool_name(name, tool["name"]),
              description: tool["description"] || tool["name"],
              params: tool["inputSchema"] || %{"type" => "object", "properties" => %{}},
              call: {__MODULE__, :call, [name, tool["name"]]}
            }
          end

        {:error, reason} ->
          Logger.warning("MCP server #{name} is unavailable: #{reason}")
          []
      end
    end)
  end

  @doc "The tools a server offers, as it describes them."
  def list_tools(name) do
    with {:ok, client} <- client(name) do
      case Anubis.Client.list_tools(client, timeout: @connect_timeout) do
        {:ok, response} -> {:ok, Anubis.MCP.Response.get_result(response)["tools"] || []}
        {:error, error} -> {:error, error_message(error)}
      end
    end
  end

  @doc false
  # The action a server tool's call runs.
  def call(server, tool, arguments, _context) do
    with {:ok, client} <- client(server) do
      case Anubis.Client.call_tool(client, tool, arguments, timeout: @call_timeout) do
        {:ok, response} ->
          result = Anubis.MCP.Response.get_result(response)
          text = content_text(result["content"] || [])
          if result["isError"], do: {:error, text}, else: {:ok, text}

        {:error, error} ->
          {:error, error_message(error)}
      end
    end
  end

  # Tool names are limited to letters, digits, _ and -, up to 64 characters.
  defp tool_name(server, tool) do
    "#{server}__#{tool}" |> String.replace(~r/[^A-Za-z0-9_-]/, "_") |> String.slice(0, 64)
  end

  defp content_text(content) do
    Enum.map_join(content, "\n", fn
      %{"type" => "text", "text" => text} -> text
      other -> Jason.encode!(other)
    end)
  end

  ## Connections

  defp client(name) do
    case Registry.lookup(Swarm.MCP.Registry, {:client, name}) do
      [{pid, _}] -> {:ok, pid}
      [] -> connect(name)
    end
  end

  defp connect(name) do
    with %Server{enabled: true} = server <-
           get_by_name(name) || {:error, "no MCP server named #{name}"},
         {:ok, transport} <- transport(server) do
      client =
        {Anubis.Client,
         name: via({:client, name}),
         transport_name: via({:transport, name}),
         transport: transport,
         client_info: %{"name" => "Swarm", "version" => "0.1.0"},
         capabilities: %{},
         protocol_version: @protocol_version}

      # Each connection runs under its own supervisor, registered by server
      # name, so it can be closed by name.
      spec = %{
        id: name,
        start:
          {Supervisor, :start_link,
           [[client], [strategy: :one_for_one, name: via({:connection, name})]]},
        type: :supervisor,
        restart: :temporary
      }

      case DynamicSupervisor.start_child(Swarm.MCP.ClientSupervisor, spec) do
        {:ok, _} -> await_ready(name)
        {:error, {:already_started, _}} -> await_ready(name)
        {:error, reason} -> {:error, "couldn't start: #{inspect(reason)}"}
      end
    else
      %Server{enabled: false} -> {:error, "#{name} is turned off"}
      {:error, message} -> {:error, message}
    end
  end

  defp transport(%Server{transport: "stdio"} = server) do
    env = if server.env == %{}, do: nil, else: server.env
    {:ok, {:stdio, command: server.command, args: server.args, env: env}}
  end

  defp transport(%Server{transport: "http", url: url} = server) do
    uri = URI.parse(url)
    path = if uri.path in [nil, ""], do: "/mcp", else: uri.path
    base = URI.to_string(%{uri | path: nil, query: nil, fragment: nil})
    {:ok, {:streamable_http, base_url: base, mcp_path: path, headers: server.headers}}
  end

  # The client connects in the background; wait until the server has said
  # what it can do.
  defp await_ready(name, waited \\ 0) do
    [{pid, _}] = Registry.lookup(Swarm.MCP.Registry, {:client, name})

    cond do
      Anubis.Client.get_server_capabilities(pid) != nil ->
        {:ok, pid}

      waited >= @connect_timeout ->
        disconnect(name)
        {:error, "didn't finish connecting within #{div(@connect_timeout, 1000)}s"}

      true ->
        Process.sleep(50)
        await_ready(name, waited + 50)
    end
  rescue
    MatchError -> {:error, "the connection closed while starting"}
  catch
    :exit, reason -> {:error, "the connection failed: #{inspect(reason)}"}
  end

  @doc "Closes a server's connection; the next use reconnects."
  def disconnect(name) do
    case Registry.lookup(Swarm.MCP.Registry, {:connection, name}) do
      [{pid, _}] -> DynamicSupervisor.terminate_child(Swarm.MCP.ClientSupervisor, pid)
      [] -> :ok
    end

    :ok
  end

  defp via(key), do: {:via, Registry, {Swarm.MCP.Registry, key}}

  defp error_message(%Anubis.MCP.Error{message: message, reason: reason}),
    do: message || to_string(reason)

  defp error_message(error) when is_binary(error), do: error
  defp error_message(error), do: inspect(error)
end
