defmodule SwarmWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use SwarmWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :inner_block, required: true

  attr :wide, :boolean, default: false, doc: "use the full width (for the session view)"

  def app(assigns) do
    ~H"""
    <header class="navbar border-b border-base-300 px-4 sm:px-6">
      <div class="flex-1 flex items-center gap-1">
        <a href={~p"/"} class="btn btn-ghost text-lg font-semibold">Swarm</a>
        <nav class="hidden sm:flex gap-1">
          <.link navigate={~p"/"} class="btn btn-ghost btn-sm">Sessions</.link>
          <.link navigate={~p"/profiles"} class="btn btn-ghost btn-sm">Agents</.link>
          <.link navigate={~p"/workflows"} class="btn btn-ghost btn-sm">Workflows</.link>
          <.link navigate={~p"/triggers"} class="btn btn-ghost btn-sm">Triggers</.link>
          <.link navigate={~p"/mcp"} class="btn btn-ghost btn-sm">MCP servers</.link>
        </nav>
      </div>
      <div class="flex-none flex items-center gap-2">
        <.theme_toggle />
        <.link
          :if={SwarmWeb.Auth.enabled?()}
          href={~p"/logout"}
          method="delete"
          class="btn btn-ghost btn-sm"
        >
          Log out
        </.link>
      </div>
    </header>
    <div :if={not SwarmWeb.Auth.enabled?()} class="bg-warning/20 text-sm px-4 sm:px-6 py-2">
      No password is set, so anyone who can reach this port can use it. Set
      <code>SWARM_PASSWORD</code>
      to require one.
    </div>
    <nav class="sm:hidden flex flex-wrap gap-1 px-4 py-2 border-b border-base-300">
      <.link navigate={~p"/"} class="btn btn-ghost btn-xs">Sessions</.link>
      <.link navigate={~p"/profiles"} class="btn btn-ghost btn-xs">Agents</.link>
      <.link navigate={~p"/workflows"} class="btn btn-ghost btn-xs">Workflows</.link>
      <.link navigate={~p"/triggers"} class="btn btn-ghost btn-xs">Triggers</.link>
      <.link navigate={~p"/mcp"} class="btn btn-ghost btn-xs">MCP</.link>
    </nav>

    <main class="px-4 py-8 sm:px-6">
      <div class={["mx-auto space-y-6", if(@wide, do: "max-w-7xl", else: "max-w-4xl")]}>
        {render_slot(@inner_block)}
      </div>
    </main>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title="We can't find the internet"
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Attempting to reconnect
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title="Something went wrong!"
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Attempting to reconnect
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
