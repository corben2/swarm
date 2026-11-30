defmodule SwarmWeb.SessionsLive do
  @moduledoc "Sessions: start a chat with any agent, and see every session."
  use SwarmWeb, :live_view

  import SwarmWeb.UI

  alias Swarm.{Profiles, Sessions}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Swarm.PubSub, "sessions")
    profiles = Profiles.list()
    default = Enum.find(profiles, &(&1.name == "Lead")) || List.first(profiles)

    {:ok,
     socket
     |> assign(page_title: "Sessions", profiles: profiles)
     |> assign(
       form:
         to_form(%{
           "profile" => default && default.name,
           "root" => default && default.root,
           "message" => ""
         })
     )
     |> assign_sessions()}
  end

  defp assign_sessions(socket), do: assign(socket, sessions: Sessions.list())

  @impl true
  def handle_event("change", %{"profile" => name} = params, socket) do
    # Picking an agent fills in its project folder, unless one was typed.
    params =
      if params["_target"] == ["profile"] do
        root = Enum.find_value(socket.assigns.profiles, &(&1.name == name && &1.root))
        Map.put(params, "root", root || "")
      else
        params
      end

    {:noreply, assign(socket, form: to_form(params))}
  end

  def handle_event("start", %{"profile" => profile, "root" => root, "message" => message}, socket) do
    root = if String.trim(root) == "", do: nil, else: String.trim(root)

    case Sessions.start(profile, message, root: root, trigger: "ui") do
      {:ok, session} ->
        {:noreply, push_navigate(socket, to: ~p"/sessions/#{session.id}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Couldn't start: #{inspect(reason)}")}
    end
  end

  @impl true
  def handle_info({:session_updated, _id}, socket), do: {:noreply, assign_sessions(socket)}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        Start a session
        <:subtitle>
          Chat with any agent. Agents that can delegate or write workflows build a swarm as they go.
        </:subtitle>
      </.header>

      <.form
        for={@form}
        id="new-session"
        phx-change="change"
        phx-submit="start"
        class="card bg-base-200"
      >
        <div class="card-body gap-2">
          <div :if={@profiles == []} class="text-sm">
            No agents yet. <.link navigate={~p"/profiles/new"} class="link">Set one up</.link>.
          </div>
          <div class="grid sm:grid-cols-2 gap-3">
            <.input
              field={@form[:profile]}
              type="select"
              label="Agent"
              options={Enum.map(@profiles, & &1.name)}
            />
            <.input
              field={@form[:root]}
              label="Project folder"
              placeholder="/path/to/project (what agents can read)"
            />
          </div>
          <.input
            field={@form[:message]}
            type="textarea"
            label="First message"
            placeholder="What should it work on? (Leave empty to start the chat later.)"
            rows="3"
          />
          <div><.button variant="primary" disabled={@profiles == []}>Start</.button></div>
        </div>
      </.form>

      <.header>Sessions</.header>
      <p :if={@sessions == []} class="text-sm opacity-70">None yet.</p>
      <.table
        :if={@sessions != []}
        id="sessions"
        rows={@sessions}
        row_click={&JS.navigate(~p"/sessions/#{&1.id}")}
      >
        <:col :let={s} label="Status"><.status_badge status={s.status} /></:col>
        <:col :let={s} label="Agent">{s.profile_name}</:col>
        <:col :let={s} label="Task">{truncate(s.input, 80)}</:col>
        <:col :let={s} label="From"><span class="opacity-70">{s.trigger}</span></:col>
        <:col :let={s} label="Tokens">{number(s.tokens)}</:col>
        <:col :let={s} label="Updated"><span class="opacity-70">{ago(s.updated_at)}</span></:col>
      </.table>
    </Layouts.app>
    """
  end
end
