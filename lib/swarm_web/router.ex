defmodule SwarmWeb.Router do
  use SwarmWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SwarmWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :authed do
    plug SwarmWeb.Auth
  end

  scope "/", SwarmWeb do
    pipe_through :browser

    get "/login", LoginController, :new
    post "/login", LoginController, :create
    delete "/logout", LoginController, :delete
  end

  scope "/", SwarmWeb do
    pipe_through [:browser, :authed]

    live_session :app, on_mount: [{SwarmWeb.Auth, :require_auth}] do
      live "/", SessionsLive, :index
      live "/sessions/:id", SessionLive, :show

      live "/profiles", ProfilesLive, :index
      live "/profiles/new", ProfilesLive, :new
      live "/profiles/:id/edit", ProfilesLive, :edit

      live "/workflows", WorkflowsLive, :index
      live "/workflows/:name", WorkflowsLive, :show

      live "/triggers", TriggersLive, :index
      live "/triggers/new", TriggersLive, :new
      live "/triggers/:id", TriggersLive, :show
      live "/triggers/:id/edit", TriggersLive, :edit

      live "/mcp", MCPLive, :index
      live "/mcp/new", MCPLive, :new
      live "/mcp/:id/edit", MCPLive, :edit
    end
  end

  pipeline :api_auth do
    plug SwarmWeb.Plugs.APIAuth
  end

  scope "/api", SwarmWeb.API do
    pipe_through [:api, :api_auth]

    post "/sessions", SessionController, :create
    get "/sessions/:id", SessionController, :show
    post "/sessions/:id/messages", SessionController, :message
    post "/sessions/:id/cancel", SessionController, :cancel
  end

  # Webhooks authenticate per trigger (see SwarmWeb.HookController).
  scope "/hooks", SwarmWeb do
    pipe_through :api

    post "/:name", HookController, :fire
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:swarm, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SwarmWeb.Telemetry
    end
  end
end
