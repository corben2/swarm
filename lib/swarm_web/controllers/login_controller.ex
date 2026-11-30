defmodule SwarmWeb.LoginController do
  use SwarmWeb, :controller

  def new(conn, _params) do
    if SwarmWeb.Auth.enabled?(),
      do: render(conn, :new, error: nil),
      else: redirect(conn, to: ~p"/")
  end

  def create(conn, %{"password" => password}) do
    if SwarmWeb.Auth.valid?(password) do
      conn
      |> configure_session(renew: true)
      |> put_session(:swarm_authed, true)
      |> redirect(to: ~p"/")
    else
      conn |> put_status(401) |> render(:new, error: "That's not the password.")
    end
  end

  def delete(conn, _params), do: conn |> configure_session(drop: true) |> redirect(to: ~p"/login")
end

defmodule SwarmWeb.LoginHTML do
  use SwarmWeb, :html

  def new(assigns) do
    ~H"""
    <div class="min-h-screen flex items-center justify-center p-4">
      <form action={~p"/login"} method="post" class="card bg-base-200 w-full max-w-sm">
        <div class="card-body gap-4">
          <h1 class="card-title">Swarm</h1>
          <input type="hidden" name="_csrf_token" value={get_csrf_token()} />
          <label class="fieldset">
            <span class="fieldset-label">Password</span>
            <input type="password" name="password" class="input w-full" autofocus required />
          </label>
          <p :if={@error} class="text-error text-sm">{@error}</p>
          <button class="btn btn-primary">Log in</button>
        </div>
      </form>
    </div>
    """
  end
end
