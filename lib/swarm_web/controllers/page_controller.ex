defmodule SwarmWeb.PageController do
  use SwarmWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
