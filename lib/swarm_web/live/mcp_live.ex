defmodule SwarmWeb.MCPLive do
  @moduledoc """
  MCP servers: configure, and test the connection. Credentials (env vars
  and headers) are kept when the field is left empty on edit, so they're
  never sent back to the browser.
  """
  use SwarmWeb, :live_view

  alias Swarm.MCP
  alias Swarm.MCP.Server

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, test: nil)}

  @impl true
  def handle_params(params, _url, socket),
    do: {:noreply, apply_action(socket, socket.assigns.live_action, params)}

  defp apply_action(socket, :index, _params),
    do: assign(socket, page_title: "MCP servers", servers: MCP.list())

  defp apply_action(socket, :new, _params) do
    server = %Server{transport: "stdio"}
    assign(socket, page_title: "New MCP server", server: server, form: form(server, %{}))
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    server = MCP.get(id)

    assign(socket,
      page_title: "Edit #{server.name}",
      server: server,
      form: form(server, %{}),
      test: nil
    )
  end

  # The form edits args, env and headers as text, one per line.
  defp form(server, params) do
    data = %{
      "name" => server.name,
      "transport" => server.transport,
      "command" => server.command,
      "args" => Enum.join(server.args || [], "\n"),
      "url" => server.url,
      "env" => "",
      "headers" => "",
      "enabled" => server.enabled
    }

    to_form(Map.merge(data, params), as: "server")
  end

  defp to_attrs(params, server) do
    %{
      "name" => params["name"],
      "transport" => params["transport"],
      "command" => params["command"],
      "url" => params["url"],
      "enabled" => params["enabled"] in ["true", true],
      "args" => params |> Map.get("args", "") |> lines(),
      "env" => pairs(params["env"], "=", server.env),
      "headers" => pairs(params["headers"], ":", server.headers)
    }
  end

  defp lines(text),
    do: text |> String.split("\n") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

  # Empty keeps what's saved.
  defp pairs(text, sep, existing) do
    case lines(text || "") do
      [] ->
        existing || %{}

      rows ->
        Map.new(rows, fn row ->
          [key, value] = row |> String.split(sep, parts: 2) |> Enum.map(&String.trim/1) |> pad()
          {key, value}
        end)
    end
  end

  defp pad([key]), do: [key, ""]
  defp pad(pair), do: pair

  @impl true
  def handle_event("validate", %{"server" => params}, socket),
    do: {:noreply, assign(socket, form: form(socket.assigns.server, params))}

  def handle_event("save", %{"server" => params}, socket) do
    attrs = to_attrs(params, socket.assigns.server)

    result =
      case socket.assigns.server do
        %Server{id: nil} -> MCP.create(attrs)
        server -> MCP.update(server, attrs)
      end

    case result do
      {:ok, server} ->
        {:noreply,
         socket
         |> put_flash(:info, "Saved #{server.name}.")
         |> push_navigate(to: ~p"/mcp/#{server.id}/edit")}

      {:error, changeset} ->
        message =
          Enum.map_join(changeset.errors, "; ", fn {field, {msg, _}} -> "#{field} #{msg}" end)

        {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("test", _params, socket) do
    test =
      case MCP.list_tools(socket.assigns.server.name) do
        {:ok, tools} -> {:ok, Enum.map(tools, &{&1["name"], &1["description"]})}
        {:error, message} -> {:error, message}
      end

    {:noreply, assign(socket, test: test)}
  end

  def handle_event("delete", _params, socket) do
    {:ok, _} = MCP.delete(socket.assigns.server)
    {:noreply, push_navigate(socket, to: ~p"/mcp")}
  end

  @impl true
  def render(%{live_action: :index} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        MCP servers
        <:subtitle>Tools agents can use. Give an agent a server on its page under Agents.</:subtitle>
        <:actions><.button navigate={~p"/mcp/new"} variant="primary">New server</.button></:actions>
      </.header>
      <p :if={@servers == []} class="text-sm opacity-70">None yet.</p>
      <.table
        :if={@servers != []}
        id="servers"
        rows={@servers}
        row_click={&JS.navigate(~p"/mcp/#{&1.id}/edit")}
      >
        <:col :let={s} label="Name"><span class="font-mono">{s.name}</span></:col>
        <:col :let={s} label="Transport">{s.transport}</:col>
        <:col :let={s} label="Runs">
          <code class="text-xs">{if s.transport == "stdio",
            do: Enum.join([s.command | s.args], " "),
            else: s.url}</code>
        </:col>
        <:col :let={s} label="On">{if s.enabled, do: "yes", else: "off"}</:col>
      </.table>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, transport: assigns.form[:transport].value)

    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        {if @server.id, do: "Edit #{@server.name}", else: "New MCP server"}
        <:actions>
          <.button navigate={~p"/mcp"}>Back</.button>
          <button :if={@server.id} phx-click="test" class="btn btn-soft">Test connection</button>
        </:actions>
      </.header>

      <div
        :if={@test}
        class={["alert", if(match?({:ok, _}, @test), do: "alert-success", else: "alert-error")]}
      >
        <div :if={match?({:ok, _}, @test)}>
          <p class="font-semibold">Connected. Tools:</p>
          <ul class="text-sm list-disc ml-5">
            <li :for={{name, description} <- elem(@test, 1)}><code>{name}</code> {description}</li>
          </ul>
        </div>
        <p :if={match?({:error, _}, @test)}>Couldn't connect: {elem(@test, 1)}</p>
      </div>

      <.form for={@form} id="mcp-form" phx-change="validate" phx-submit="save" class="space-y-4">
        <div class="grid sm:grid-cols-2 gap-3">
          <.input field={@form[:name]} label="Name (prefixes its tools)" placeholder="github" />
          <.input
            field={@form[:transport]}
            type="select"
            label="Transport"
            options={[{"Local command (stdio)", "stdio"}, {"Remote (HTTP)", "http"}]}
          />
        </div>

        <div :if={@transport == "stdio"} class="space-y-3">
          <.input field={@form[:command]} label="Command" placeholder="npx" />
          <.input
            field={@form[:args]}
            type="textarea"
            rows="3"
            label="Arguments, one per line"
            placeholder="-y\n@modelcontextprotocol/server-github"
          />
          <.input
            field={@form[:env]}
            type="textarea"
            rows="3"
            label={"Environment variables, KEY=value per line" <> saved_note(@server.env)}
          />
        </div>

        <div :if={@transport == "http"} class="space-y-3">
          <.input field={@form[:url]} label="URL" placeholder="https://example.com/mcp" />
          <.input
            field={@form[:headers]}
            type="textarea"
            rows="3"
            label={"Headers, Name: value per line" <> saved_note(@server.headers)}
          />
        </div>

        <.input field={@form[:enabled]} type="checkbox" label="On" />
        <div class="flex gap-2">
          <.button variant="primary">Save</.button>
          <button
            :if={@server.id}
            type="button"
            phx-click="delete"
            class="btn btn-error btn-soft"
            data-confirm="Delete this server?"
          >Delete</button>
        </div>
      </.form>
    </Layouts.app>
    """
  end

  defp saved_note(map) when map_size(map) > 0,
    do: " (#{map_size(map)} saved; leave empty to keep them)"

  defp saved_note(_), do: ""
end
