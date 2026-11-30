defmodule SwarmWeb.TriggersLive do
  @moduledoc "Triggers: webhooks and schedules that start sessions."
  use SwarmWeb, :live_view

  import SwarmWeb.UI

  alias Swarm.{Profiles, Triggers}
  alias Swarm.Triggers.Trigger

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, reveal: false)}

  @impl true
  def handle_params(params, _url, socket),
    do: {:noreply, apply_action(socket, socket.assigns.live_action, params)}

  defp apply_action(socket, :index, _params),
    do: assign(socket, page_title: "Triggers", triggers: Triggers.list())

  defp apply_action(socket, :new, _params) do
    trigger = %Trigger{kind: "webhook", input_template: "{{payload}}"}

    assign(socket,
      page_title: "New trigger",
      trigger: trigger,
      form: to_form(Triggers.change(trigger))
    )
  end

  defp apply_action(socket, :edit, %{"id" => id}) do
    trigger = Triggers.get(id)

    assign(socket,
      page_title: "Edit #{trigger.name}",
      trigger: trigger,
      form: to_form(Triggers.change(trigger))
    )
  end

  defp apply_action(socket, :show, %{"id" => id}) do
    trigger = Triggers.get(id)
    assign(socket, page_title: trigger.name, trigger: trigger, runs: Triggers.runs(trigger.id))
  end

  @impl true
  def handle_event("validate", %{"trigger" => params}, socket) do
    changeset = socket.assigns.trigger |> Triggers.change(params) |> Map.put(:action, :validate)
    {:noreply, assign(socket, form: to_form(changeset))}
  end

  def handle_event("save", %{"trigger" => params}, socket) do
    result =
      case socket.assigns.trigger do
        %Trigger{id: nil} -> Triggers.create(params)
        trigger -> Triggers.update(trigger, params)
      end

    case result do
      {:ok, trigger} -> {:noreply, push_navigate(socket, to: ~p"/triggers/#{trigger.id}")}
      {:error, changeset} -> {:noreply, assign(socket, form: to_form(changeset))}
    end
  end

  def handle_event("reveal", _params, socket),
    do: {:noreply, assign(socket, reveal: !socket.assigns.reveal)}

  def handle_event("rotate", _params, socket) do
    {:ok, trigger} = Triggers.rotate_secret(socket.assigns.trigger)

    {:noreply,
     socket
     |> assign(trigger: trigger, reveal: true)
     |> put_flash(:info, "New secret made; the old one no longer works.")}
  end

  def handle_event("fire", _params, socket) do
    case Triggers.fire(socket.assigns.trigger, %{"test" => true}) do
      {:ok, session} ->
        {:noreply, push_navigate(socket, to: ~p"/sessions/#{session.id}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Couldn't start: #{inspect(reason)}")}
    end
  end

  def handle_event("delete", _params, socket) do
    {:ok, _} = Triggers.delete(socket.assigns.trigger)
    {:noreply, push_navigate(socket, to: ~p"/triggers")}
  end

  defp webhook_url(trigger), do: SwarmWeb.Endpoint.url() <> "/hooks/" <> trigger.name

  defp curl_example(trigger, reveal?) do
    secret = if reveal?, do: trigger.secret, else: "<secret>"

    Enum.join(
      [
        "curl -X POST #{webhook_url(trigger)} \\",
        "  -H 'content-type: application/json' \\",
        "  -H 'x-swarm-secret: #{secret}' \\",
        ~s(  -d '{"title": "Something happened"}')
      ],
      "\n"
    )
  end

  @impl true
  def render(%{live_action: :index} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        Triggers
        <:subtitle>
          Start an agent from a webhook or on a schedule. Triggered sessions run as tasks.
        </:subtitle>
        <:actions>
          <.button navigate={~p"/triggers/new"} variant="primary">New trigger</.button>
        </:actions>
      </.header>
      <p :if={@triggers == []} class="text-sm opacity-70">None yet.</p>
      <.table
        :if={@triggers != []}
        id="triggers"
        rows={@triggers}
        row_click={&JS.navigate(~p"/triggers/#{&1.id}")}
      >
        <:col :let={t} label="Name"><span class="font-mono">{t.name}</span></:col>
        <:col :let={t} label="Kind">{t.kind}{if t.schedule, do: " (#{t.schedule})"}</:col>
        <:col :let={t} label="Agent">{t.profile_name}</:col>
        <:col :let={t} label="On">{if t.enabled, do: "yes", else: "off"}</:col>
        <:col :let={t} label="Last fired">
          <span class="opacity-70">{ago(t.last_fired_at)}</span>
        </:col>
      </.table>
    </Layouts.app>
    """
  end

  def render(%{live_action: :show} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        <span class="font-mono">{@trigger.name}</span>
        <:subtitle>
          Starts
          <b>{@trigger.profile_name}</b> {if @trigger.kind == "schedule",
            do: "on the schedule #{@trigger.schedule} (UTC)",
            else: "when the webhook is called"}.
        </:subtitle>
        <:actions>
          <.button navigate={~p"/triggers/#{@trigger.id}/edit"}>Edit</.button>
          <button phx-click="fire" class="btn btn-soft">Fire now</button>
        </:actions>
      </.header>

      <div :if={@trigger.kind == "webhook"} class="card bg-base-200">
        <div class="card-body gap-2 text-sm">
          <div><span class="opacity-70">URL:</span> <code>{webhook_url(@trigger)}</code></div>
          <div class="flex items-center gap-2">
            <span class="opacity-70">Secret:</span>
            <code>{if @reveal, do: @trigger.secret, else: "••••••••••••"}</code>
            <button phx-click="reveal" class="btn btn-xs">{if @reveal, do: "Hide", else: "Show"}</button>
            <button
              phx-click="rotate"
              class="btn btn-xs"
              data-confirm="Make a new secret? The old one stops working."
            >New secret</button>
          </div>
          <p class="opacity-70">
            Send JSON with the secret in an <code>x-swarm-secret</code> header, or sign it like GitHub
            (<code>x-hub-signature-256</code>, using the secret as the webhook secret).
          </p>
          <pre class="bg-base-300 p-2 rounded overflow-x-auto text-xs">{curl_example(@trigger, @reveal)}</pre>
        </div>
      </div>

      <div class="card bg-base-200">
        <div class="card-body gap-1 text-sm">
          <div class="opacity-70">Task given to the agent:</div>
          <pre class="whitespace-pre-wrap">{@trigger.input_template}</pre>
        </div>
      </div>

      <.header>Recent runs</.header>
      <p :if={@runs == []} class="text-sm opacity-70">It hasn't fired yet.</p>
      <.table :if={@runs != []} id="runs" rows={@runs}>
        <:col :let={r} label="When"><span class="opacity-70">{ago(r.inserted_at)}</span></:col>
        <:col :let={r} label="Status">{r.status}</:col>
        <:col :let={r} label="Session">
          <.link :if={r.session_id} navigate={~p"/sessions/#{r.session_id}"} class="link">open</.link>
          <span :if={r.error} class="text-error">{r.error}</span>
        </:col>
        <:col :let={r} label="Payload"><code class="text-xs">{truncate(r.payload, 100)}</code></:col>
      </.table>

      <button
        phx-click="delete"
        class="btn btn-error btn-soft btn-sm"
        data-confirm="Delete this trigger?"
      >Delete trigger</button>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, profiles: Enum.map(Profiles.list(), & &1.name))

    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        {if @trigger.id, do: "Edit #{@trigger.name}", else: "New trigger"}
        <:actions><.button navigate={~p"/triggers"}>Back</.button></:actions>
      </.header>
      <.form for={@form} id="trigger-form" phx-change="validate" phx-submit="save" class="space-y-4">
        <div class="grid sm:grid-cols-3 gap-3">
          <.input field={@form[:name]} label="Name (in the URL)" placeholder="github-prs" />
          <.input
            field={@form[:kind]}
            type="select"
            label="Kind"
            options={[{"Webhook", "webhook"}, {"Schedule", "schedule"}]}
          />
          <.input field={@form[:profile_name]} type="select" label="Agent" options={@profiles} />
        </div>
        <.input
          :if={Phoenix.HTML.Form.input_value(@form, :kind) == "schedule"}
          field={@form[:schedule]}
          label="Schedule (cron, UTC)"
          placeholder="0 9 * * 1-5"
        />
        <.input field={@form[:input_template]} type="textarea" rows="4" label="Task for the agent" />
        <p class="text-xs opacity-70 -mt-2">
          Use <code>&#123;&#123;payload.field&#125;&#125;</code>
          for a field of the webhook's JSON, or <code>&#123;&#123;payload&#125;&#125;</code>
          for all of it.
        </p>
        <.input field={@form[:root]} label="Project folder (optional; defaults to the agent's)" />
        <.input field={@form[:enabled]} type="checkbox" label="On" />
        <.button variant="primary">Save</.button>
      </.form>
    </Layouts.app>
    """
  end
end
