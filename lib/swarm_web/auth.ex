defmodule SwarmWeb.Auth do
  @moduledoc """
  A single password for the UI, from `SWARM_PASSWORD`. Without one, the UI
  is open (with a warning in the header), which is fine on localhost only.
  """

  import Plug.Conn
  import Phoenix.Controller

  def enabled?, do: password() not in [nil, ""]

  defp password, do: Application.get_env(:swarm, :password)

  def valid?(given), do: enabled?() and Plug.Crypto.secure_compare(given, password())

  # Plug for browser routes.
  def init(opts), do: opts

  def call(conn, _opts) do
    if not enabled?() or get_session(conn, :swarm_authed) == true do
      conn
    else
      conn |> redirect(to: "/login") |> halt()
    end
  end

  # on_mount for LiveViews, so a live navigation can't skip the check.
  def on_mount(:require_auth, _params, session, socket) do
    if not enabled?() or session["swarm_authed"] == true,
      do: {:cont, socket},
      else: {:halt, Phoenix.LiveView.redirect(socket, to: "/login")}
  end
end
