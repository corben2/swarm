defmodule SwarmWeb.SessionLive do
  @moduledoc """
  One session: the chat with its agent, a live tree of the swarm under it,
  and the details of whichever agent or workflow is selected.
  """
  use SwarmWeb, :live_view

  import SwarmWeb.UI

  alias Swarm.Sessions

  @refresh_ms 300

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Sessions.get(id) do
      nil ->
        {:ok, socket |> put_flash(:error, "No such session.") |> push_navigate(to: ~p"/")}

      session ->
        if connected?(socket), do: Phoenix.PubSub.subscribe(Swarm.PubSub, "session:" <> id)

        {:ok,
         socket
         |> assign(page_title: "#{session.profile_name} session", id: id, session: session)
         |> assign(
           messages: Sessions.messages(id),
           events: [],
           selected: id,
           refresh_scheduled: false
         )
         |> assign(form: to_form(%{"text" => ""}))
         |> refresh()}
    end
  end

  defp refresh(socket) do
    id = socket.assigns.id
    tree = Sessions.tree(id)
    selected = if in_tree?(tree, socket.assigns.selected), do: socket.assigns.selected, else: id

    assign(socket,
      session: Sessions.get(id),
      tree: tree,
      selected: selected,
      detail: detail(selected),
      refresh_scheduled: false
    )
  end

  defp in_tree?(%{id: id}, id), do: true
  defp in_tree?(%{children: children}, id), do: Enum.any?(children, &in_tree?(&1, id))

  # Updates are batched, so a busy swarm doesn't re-render on every event.
  defp schedule_refresh(%{assigns: %{refresh_scheduled: true}} = socket), do: socket

  defp schedule_refresh(socket) do
    Process.send_after(self(), :refresh, @refresh_ms)
    assign(socket, refresh_scheduled: true)
  end

  @impl true
  def handle_info(:refresh, socket), do: {:noreply, refresh(socket)}

  def handle_info({:message, message}, socket) do
    messages =
      if Enum.any?(socket.assigns.messages, &(&1.id == message.id)),
        do: socket.assigns.messages,
        else: socket.assigns.messages ++ [message]

    {:noreply, assign(socket, messages: messages)}
  end

  def handle_info({:event, node, event}, socket) do
    entry = %{node: node, text: describe(event), at: DateTime.utc_now()}

    {:noreply,
     socket
     |> assign(events: Enum.take([entry | socket.assigns.events], 200))
     |> schedule_refresh()}
  end

  def handle_info({:finished, _status}, socket), do: {:noreply, refresh(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_event("send", %{"text" => text}, socket) do
    text = String.trim(text)

    if text == "" do
      {:noreply, socket}
    else
      case Sessions.send_message(socket.assigns.id, text) do
        {:ok, _} -> {:noreply, assign(socket, form: to_form(%{"text" => ""}))}
        {:error, _} -> {:noreply, put_flash(socket, :error, "This session has ended.")}
      end
    end
  end

  def handle_event("select", %{"node" => node}, socket),
    do: {:noreply, assign(socket, selected: node, detail: detail(node))}

  def handle_event("finish", _params, socket) do
    Sessions.finish(socket.assigns.id)
    {:noreply, put_flash(socket, :info, "The chat will end when the agent next waits for you.")}
  end

  def handle_event("cancel", _params, socket) do
    Sessions.cancel(socket.assigns.id)
    {:noreply, socket |> put_flash(:info, "Cancelled.") |> refresh()}
  end

  def handle_event("cancel_node", %{"node" => node}, socket) do
    Sluice.cancel(node)
    {:noreply, refresh(socket)}
  end

  ## What's shown for the selected node

  defp detail(node) do
    case Sluice.status(node) do
      {:ok, %{module: Sluice.AI.DynamicAgent, state: %{opts: opts, loop: loop}} = status} ->
        %{
          kind: :agent,
          id: node,
          label: get_in(opts, [:context, :profile]) || "agent",
          running: status.running,
          turns: loop.turn,
          usage: loop.usage,
          messages: Enum.take(loop.messages, -40)
        }

      {:ok, %{module: Swarm.AgentWorkflow, state: %{wf: wf} = state} = status} ->
        %{
          kind: :workflow,
          id: node,
          label: wf.name,
          version: Map.get(wf, :version),
          running: status.running,
          actions_started: state.actions_started,
          state: inspect(state.user_state, pretty: true, limit: 50, printable_limit: 2_000),
          source: wf.source
        }

      {:ok, status} ->
        %{kind: :other, id: node, label: inspect(status.module), running: status.running}

      {:error, :not_found} ->
        %{kind: :gone, id: node}
    end
  end

  ## Event log

  defp describe({:started, _module}), do: "started"
  defp describe({:resumed, _module}), do: "resumed after a restart"
  defp describe({:action_started, tag, _call}), do: "→ " <> tag_label(tag)

  defp describe({:action_finished, tag, output}),
    do: "✓ " <> tag_label(tag) <> output_summary(tag, output)

  defp describe({:child_started, child, module}), do: "started #{short_module(module)} #{child}"
  defp describe({:stopped, result}), do: "stopped: " <> truncate(inspect(result, limit: 5), 160)
  defp describe(other), do: truncate(inspect(other, limit: 5), 160)

  defp tag_label({:llm, turn, 0}), do: "model, turn #{turn}"
  defp tag_label({:llm, turn, attempt}), do: "model, turn #{turn} (retry #{attempt})"
  defp tag_label({:tool, id}), do: "tool call #{id}"
  defp tag_label({:input, _}), do: "waiting for the person"
  defp tag_label(tag), do: inspect(tag)

  defp output_summary({:llm, _, _}, {:ok, %{tool_calls: [_ | _] = calls}}),
    do: ": calls " <> Enum.map_join(calls, ", ", & &1.name)

  defp output_summary({:llm, _, _}, {:ok, %{text: text}}), do: ": " <> truncate(text, 120)

  defp output_summary(_tag, output),
    do: ": " <> truncate(inspect(output, limit: 5, printable_limit: 120), 160)

  defp short_module(Sluice.AI.DynamicAgent), do: "agent"
  defp short_module(Swarm.AgentWorkflow), do: "workflow"
  defp short_module(module), do: inspect(module)

  defp active?(session), do: session.status in ~w(running waiting)

  ## Rendering

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} wide>
      <div class="flex flex-wrap items-center gap-3">
        <.link navigate={~p"/"} class="btn btn-ghost btn-sm">← Sessions</.link>
        <h1 class="text-xl font-semibold">{@session.profile_name}</h1>
        <.status_badge status={@session.status} />
        <span class="text-sm opacity-70">{number(@session.tokens)} tokens · {@session.trigger}</span>
        <span :if={@session.root} class="text-sm opacity-70 font-mono">{@session.root}</span>
        <div class="flex-1"></div>
        <button :if={active?(@session)} phx-click="finish" class="btn btn-sm">End chat</button>
        <button
          :if={active?(@session)}
          phx-click="cancel"
          class="btn btn-sm btn-error btn-soft"
          data-confirm="Cancel this session and everything running under it?"
        >
          Cancel
        </button>
      </div>

      <div class="grid lg:grid-cols-5 gap-6">
        <section class="lg:col-span-3 space-y-4">
          <div id="chat" class="space-y-3">
            <div
              :for={m <- @messages}
              class={["chat", if(m.role == "user", do: "chat-end", else: "chat-start")]}
            >
              <div class="chat-header text-xs opacity-60">
                {if m.role == "user", do: "You", else: @session.profile_name} · {ago(m.inserted_at)}
                <span :if={m.role == "user" and not m.delivered} class="italic">(not read yet)</span>
              </div>
              <div class={[
                "chat-bubble whitespace-pre-wrap",
                if(m.role == "user", do: "chat-bubble-primary")
              ]}>
                {m.content}
              </div>
            </div>
            <p :if={@messages == []} class="text-sm opacity-70">No messages yet.</p>
            <p :if={@session.status == "running"} class="text-sm opacity-70 italic">Working…</p>
          </div>

          <.form
            :if={active?(@session)}
            for={@form}
            id="message-form"
            phx-submit="send"
            class="flex gap-2 items-end"
          >
            <div class="flex-1">
              <.input
                field={@form[:text]}
                type="textarea"
                rows="3"
                placeholder="Message the agent…"
              />
            </div>
            <.button variant="primary">Send</.button>
          </.form>

          <div :if={not active?(@session) and @session.result} class="card bg-base-200">
            <div class="card-body">
              <h2 class="card-title text-base">Result</h2>
              <p class="whitespace-pre-wrap text-sm">{@session.result}</p>
            </div>
          </div>
        </section>

        <aside class="lg:col-span-2 space-y-4">
          <div class="card bg-base-200">
            <div class="card-body p-4">
              <h2 class="font-semibold">Swarm</h2>
              <p :if={@tree.module == nil} class="text-sm opacity-70">Nothing is running.</p>
              <ul :if={@tree.module != nil} class="text-sm">
                <.tree_node node={@tree} selected={@selected} />
              </ul>
            </div>
          </div>

          <.node_detail :if={@tree.module != nil} detail={@detail} />

          <div class="card bg-base-200">
            <div class="card-body p-4">
              <h2 class="font-semibold">Events</h2>
              <ul class="text-xs font-mono space-y-1 max-h-80 overflow-y-auto">
                <li :for={e <- @events} class="break-words">
                  <span class="opacity-50">{Calendar.strftime(e.at, "%H:%M:%S")}</span>
                  <span :if={e.node != @id} class="opacity-60">[{e.node}]</span>
                  {e.text}
                </li>
                <li :if={@events == []} class="opacity-60">Events appear here as they happen.</li>
              </ul>
            </div>
          </div>
        </aside>
      </div>
    </Layouts.app>
    """
  end

  attr :node, :map, required: true
  attr :selected, :string, required: true

  defp tree_node(assigns) do
    ~H"""
    <li class="my-1">
      <button
        phx-click="select"
        phx-value-node={@node.id}
        class={[
          "btn btn-xs justify-start",
          if(@node.id == @selected, do: "btn-primary", else: "btn-ghost")
        ]}
      >
        <.icon
          name={if @node.module == Swarm.AgentWorkflow, do: "hero-queue-list", else: "hero-user"}
          class="size-3"
        />
        {@node.label}
      </button>
      <ul :if={@node.children != []} class="ml-4 border-l border-base-300 pl-2">
        <.tree_node :for={child <- @node.children} node={child} selected={@selected} />
      </ul>
    </li>
    """
  end

  attr :detail, :map, required: true

  defp node_detail(%{detail: %{kind: :gone}} = assigns) do
    ~H"""
    <div class="card bg-base-200">
      <div class="card-body p-4 text-sm opacity-70">That one has finished.</div>
    </div>
    """
  end

  defp node_detail(%{detail: %{kind: :agent}} = assigns) do
    ~H"""
    <div class="card bg-base-200">
      <div class="card-body p-4 gap-2">
        <div class="flex items-center gap-2">
          <h2 class="font-semibold">Agent: {@detail.label}</h2>
          <span class="text-xs opacity-70">turn {@detail.turns} · {number(
            @detail.usage.input + @detail.usage.output
          )} tokens</span>
          <div class="flex-1"></div>
          <button
            phx-click="cancel_node"
            phx-value-node={@detail.id}
            class="btn btn-xs btn-ghost"
            data-confirm="Cancel this agent and what it started?"
          >Cancel</button>
        </div>
        <p :if={@detail.running != []} class="text-xs opacity-70">
          Running: {Enum.map_join(@detail.running, ", ", &tag_label/1)}
        </p>
        <div class="space-y-2 max-h-[28rem] overflow-y-auto text-sm">
          <div :for={m <- @detail.messages} class="border-l-2 border-base-300 pl-2">
            <div class="text-xs font-semibold opacity-70">{message_role(m)}</div>
            <div :if={m[:content] not in [nil, ""]} class="whitespace-pre-wrap">
              {truncate(m.content, 2_000)}
            </div>
            <div :for={call <- Map.get(m, :tool_calls, [])} class="font-mono text-xs">
              → {call.name}({truncate(Jason.encode!(call.args), 300)})
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp node_detail(%{detail: %{kind: :workflow}} = assigns) do
    ~H"""
    <div class="card bg-base-200">
      <div class="card-body p-4 gap-2">
        <div class="flex items-center gap-2">
          <h2 class="font-semibold">Workflow: {@detail.label}</h2>
          <span :if={@detail.version} class="text-xs opacity-70">v{@detail.version} · {@detail.actions_started} actions</span>
          <div class="flex-1"></div>
          <button
            phx-click="cancel_node"
            phx-value-node={@detail.id}
            class="btn btn-xs btn-ghost"
            data-confirm="Cancel this workflow and what it started?"
          >Cancel</button>
        </div>
        <p :if={@detail.running != []} class="text-xs opacity-70">
          Running: {Enum.map_join(@detail.running, ", ", &inspect/1)}
        </p>
        <div class="text-xs font-semibold opacity-70">State</div>
        <pre class="text-xs overflow-x-auto bg-base-300 p-2 rounded">{@detail.state}</pre>
        <details>
          <summary class="text-xs cursor-pointer">Source</summary>
          <pre class="text-xs overflow-x-auto bg-base-300 p-2 rounded">{@detail.source}</pre>
        </details>
      </div>
    </div>
    """
  end

  defp node_detail(assigns) do
    ~H"""
    <div class="card bg-base-200">
      <div class="card-body p-4 text-sm">{@detail.label}</div>
    </div>
    """
  end

  defp message_role(%{role: :tool}), do: "tool result"
  defp message_role(%{role: :assistant}), do: "agent"
  defp message_role(%{role: :user}), do: "task / person"
  defp message_role(%{role: role}), do: to_string(role)
end
