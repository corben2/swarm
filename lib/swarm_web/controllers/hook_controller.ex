defmodule SwarmWeb.HookController do
  @moduledoc """
  `POST /hooks/:name` fires a webhook trigger. Authenticate with an
  `x-swarm-secret: <secret>` header, or GitHub-style `x-hub-signature-256`.
  The JSON body is the payload. Returns 202 with the session id.
  """

  use SwarmWeb, :controller

  alias Swarm.Triggers

  def fire(conn, %{"name" => name}) do
    trigger = Triggers.get_by_name(name)

    cond do
      is_nil(trigger) or trigger.kind != "webhook" ->
        conn |> put_status(404) |> json(%{error: "no such webhook"})

      not Triggers.authorized?(trigger, conn.req_headers, conn.assigns[:raw_body] || "") ->
        conn |> put_status(401) |> json(%{error: "unauthorized"})

      not trigger.enabled ->
        conn |> put_status(409) |> json(%{error: "this webhook is turned off"})

      true ->
        payload = Map.drop(conn.body_params, ["name"])

        case Triggers.fire(trigger, payload) do
          {:ok, session} -> conn |> put_status(202) |> json(%{session_id: session.id})
          {:error, reason} -> conn |> put_status(422) |> json(%{error: inspect(reason)})
        end
    end
  end
end
