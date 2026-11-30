defmodule SwarmWeb.WorkflowsLive do
  @moduledoc "Workflows agents have written: list, read, delete."
  use SwarmWeb, :live_view

  import SwarmWeb.UI

  alias Swarm.Workflows

  @impl true
  def mount(_params, _session, socket), do: {:ok, socket}

  @impl true
  def handle_params(%{"name" => name}, _url, socket) do
    case Workflows.get(name) do
      {:ok, wf} ->
        {:noreply,
         assign(socket, page_title: name, workflow: wf, versions: Workflows.versions(name))}

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "No workflow named #{name}.")
         |> push_navigate(to: ~p"/workflows")}
    end
  end

  def handle_params(_params, _url, socket),
    do: {:noreply, assign(socket, page_title: "Workflows", workflows: Workflows.list_full())}

  @impl true
  def handle_event("delete", %{"name" => name}, socket) do
    :ok = Workflows.delete(name)

    {:noreply,
     socket |> put_flash(:info, "Deleted #{name}.") |> push_navigate(to: ~p"/workflows")}
  end

  def handle_event("show_version", %{"version" => version}, socket) do
    version = String.to_integer(version)
    source = Enum.find_value(socket.assigns.versions, &(&1.version == version && &1.source))

    {:noreply,
     assign(socket, workflow: %{socket.assigns.workflow | source: source, version: version})}
  end

  @impl true
  def render(%{live_action: :index} = assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        Workflows
        <:subtitle>Sluices written by agents, to run a process the same way every time.</:subtitle>
      </.header>
      <p :if={@workflows == []} class="text-sm opacity-70">
        None yet. Agents that can write workflows save them here as they work.
      </p>
      <.table
        :if={@workflows != []}
        id="workflows"
        rows={@workflows}
        row_click={&JS.navigate(~p"/workflows/#{&1.name}")}
      >
        <:col :let={w} label="Name"><span class="font-mono">{w.name}</span></:col>
        <:col :let={w} label="Does">{truncate(w.description, 100)}</:col>
        <:col :let={w} label="Version">v{w.version}</:col>
        <:col :let={w} label="Updated"><span class="opacity-70">{ago(w.updated_at)}</span></:col>
      </.table>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <.header>
        <span class="font-mono">{@workflow.name}</span>
        <:subtitle>{@workflow.description}</:subtitle>
        <:actions>
          <.button navigate={~p"/workflows"}>Back</.button>
          <button
            phx-click="delete"
            phx-value-name={@workflow.name}
            class="btn btn-error btn-soft"
            data-confirm="Delete this workflow and its history?"
          >
            Delete
          </button>
        </:actions>
      </.header>
      <div class="flex flex-wrap gap-1 items-center text-sm">
        <span class="opacity-70 mr-1">Versions:</span>
        <button
          :for={v <- @versions}
          phx-click="show_version"
          phx-value-version={v.version}
          class={[
            "btn btn-xs",
            if(v.version == @workflow.version, do: "btn-primary", else: "btn-ghost")
          ]}
        >
          v{v.version}
        </button>
      </div>
      <pre class="text-sm bg-base-200 p-4 rounded overflow-x-auto">{@workflow.source}</pre>
    </Layouts.app>
    """
  end
end
