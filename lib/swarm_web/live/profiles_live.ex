defmodule SwarmWeb.ProfilesLive do
  @moduledoc "Agents (profiles): list, create and edit."
  use SwarmWeb, :live_view

  import SwarmWeb.UI

  alias Swarm.{MCP, Profiles}
  alias Swarm.Profiles.Profile

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, profiles: Profiles.list())}

  @impl true
  def handle_params(params, _url, socket),
    do: {:noreply, apply_action(socket, socket.assigns.live_action, params)}

  defp apply_action(socket, :index, _params),
    do: assign(socket, page_title: "Agents", profile: nil, form: nil, profiles: Profiles.list())

  defp apply_action(socket, :new, _params) do
    profile = %Profile{mode: "chat", tools: ["files"]}

    assign(socket,
      page_title: "New agent",
      profile: profile,
      form: to_form(Profiles.change(profile))
    )
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    profile = Profiles.get(id)

    assign(socket,
      page_title: "Edit #{profile.name}",
      profile: profile,
      form: to_form(Profiles.change(profile))
    )
  end

  @impl true
  def handle_event("validate", %{"profile" => params}, socket) do
    changeset = socket.assigns.profile |> Profiles.change(params) |> Map.put(:action, :validate)
    {:noreply, assign(socket, form: to_form(changeset))}
  end

  def handle_event("save", %{"profile" => params}, socket) do
    result =
      case socket.assigns.profile do
        %Profile{id: nil} -> Profiles.create(params)
        profile -> Profiles.update(profile, params)
      end

    case result do
      {:ok, profile} ->
        {:noreply,
         socket |> put_flash(:info, "Saved #{profile.name}.") |> push_navigate(to: ~p"/profiles")}

      {:error, changeset} ->
        {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    {:ok, profile} = id |> Profiles.get() |> Profiles.delete()

    {:noreply,
     socket |> put_flash(:info, "Deleted #{profile.name}.") |> assign(profiles: Profiles.list())}
  end

  @impl true
  def render(%{live_action: :index} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        Agents
        <:subtitle>
          Each agent has its own prompt, model, tools and permissions. Any of them can lead a session.
        </:subtitle>
        <:actions>
          <.button navigate={~p"/profiles/new"} variant="primary">New agent</.button>
        </:actions>
      </.header>
      <.table id="profiles" rows={@profiles} row_click={&JS.navigate(~p"/profiles/#{&1.id}/edit")}>
        <:col :let={p} label="Name">
          <span class="font-semibold">{p.name}</span>
          <span :if={p.created_by == "agent"} class="badge badge-ghost badge-sm ml-1">made by an agent</span>
        </:col>
        <:col :let={p} label="Does">{truncate(p.description, 90)}</:col>
        <:col :let={p} label="Can">
          <span :if={p.can_delegate} class="badge badge-sm mr-1">delegate</span>
          <span :if={p.can_write_workflows} class="badge badge-sm mr-1">workflows</span>
          <span :for={t <- p.tools} class="badge badge-ghost badge-sm mr-1">{t}</span>
          <span :for={s <- p.mcp_servers} class="badge badge-ghost badge-sm mr-1">mcp:{s}</span>
        </:col>
        <:col :let={p} label="Mode">{p.mode}</:col>
        <:action :let={p}>
          <.link
            phx-click="delete"
            phx-value-id={p.id}
            data-confirm={"Delete #{p.name}?"}
            class="link link-error text-sm"
          >Delete</.link>
        </:action>
      </.table>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        tool_options: Profiles.builtin_tools(),
        mcp_options: Enum.map(MCP.list(), & &1.name),
        delegate_options: for(p <- Profiles.list(), p.name != assigns.profile.name, do: p.name)
      )

    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        {if @profile.id, do: "Edit #{@profile.name}", else: "New agent"}
        <:actions><.button navigate={~p"/profiles"}>Back</.button></:actions>
      </.header>

      <.form for={@form} id="profile-form" phx-change="validate" phx-submit="save" class="space-y-4">
        <div class="grid sm:grid-cols-2 gap-3">
          <.input field={@form[:name]} label="Name" placeholder="CodeReviewer" />
          <.input
            field={@form[:model]}
            label="Model"
            placeholder={"Default: #{Application.get_env(:sluice_ai, :model) || "set SWARM_MODEL"}"}
          />
        </div>
        <.input field={@form[:description]} label="What it does (other agents see this)" />
        <.input field={@form[:system_prompt]} type="textarea" label="System prompt" rows="8" />

        <div class="grid sm:grid-cols-3 gap-3">
          <.input
            field={@form[:mode]}
            type="select"
            label="Mode"
            options={[
              {"Chat: waits for you after each answer", "chat"},
              {"Task: stops at its answer", "task"}
            ]}
          />
          <.input field={@form[:max_turns]} type="number" label="Max model calls" />
          <.input field={@form[:max_tokens]} type="number" label="Token budget (optional)" />
        </div>
        <.input field={@form[:root]} label="Default project folder" placeholder="/path/to/project" />

        <.checkgroup
          field={@form[:tools]}
          label="Built-in tools"
          options={@tool_options}
          hint="files: read-only access to the session's project folder."
        />
        <.checkgroup field={@form[:mcp_servers]} label="MCP servers" options={@mcp_options} />

        <fieldset class="fieldset">
          <legend class="fieldset-legend">Swarm powers</legend>
          <.input
            field={@form[:can_delegate]}
            type="checkbox"
            label="Can hand tasks to other agents (and define new ones)"
          />
          <.input
            field={@form[:can_write_workflows]}
            type="checkbox"
            label="Can write and run workflows (Sluices)"
          />
        </fieldset>
        <.checkgroup
          field={@form[:delegates]}
          label="Agents it may hand work to"
          options={@delegate_options}
          hint="None checked means any agent."
        />

        <.button variant="primary">Save</.button>
      </.form>
    </Layouts.app>
    """
  end
end
