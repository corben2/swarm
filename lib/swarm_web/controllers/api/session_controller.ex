defmodule SwarmWeb.API.SessionController do
  @moduledoc """
  The sessions API.

    * `POST /api/sessions` with `{"profile": name, "input": text, "root": path,
      "mode": "task" | "chat"}` starts a session; returns `{"id": ...}`.
    * `GET /api/sessions/:id` returns its status, result, tokens and chat.
    * `POST /api/sessions/:id/messages` with `{"text": ...}` sends a message.
    * `POST /api/sessions/:id/cancel` cancels it.
  """

  use SwarmWeb, :controller

  alias Swarm.Sessions

  def create(conn, %{"profile" => profile} = params) do
    opts =
      [trigger: "api", root: params["root"], mode: params["mode"]]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)

    case Sessions.start(profile, params["input"], opts) do
      {:ok, session} -> conn |> put_status(201) |> json(%{id: session.id, status: session.status})
      {:error, reason} -> conn |> put_status(422) |> json(%{error: message(reason)})
    end
  end

  def create(conn, _params), do: conn |> put_status(422) |> json(%{error: "profile is required"})

  def show(conn, %{"id" => id}) do
    case Sessions.get(id) do
      nil ->
        conn |> put_status(404) |> json(%{error: "not found"})

      session ->
        json(conn, %{
          id: session.id,
          profile: session.profile_name,
          trigger: session.trigger,
          status: session.status,
          result: session.result,
          tokens: session.tokens,
          messages:
            for(
              m <- Sessions.messages(id),
              do: %{role: m.role, content: m.content, at: m.inserted_at}
            )
        })
    end
  end

  def message(conn, %{"id" => id, "text" => text}) when is_binary(text) do
    case Sessions.send_message(id, text) do
      {:ok, _} -> conn |> put_status(202) |> json(%{ok: true})
      {:error, :not_found} -> conn |> put_status(404) |> json(%{error: "not found"})
      {:error, :finished} -> conn |> put_status(409) |> json(%{error: "the session has ended"})
    end
  end

  def message(conn, _params), do: conn |> put_status(422) |> json(%{error: "text is required"})

  def cancel(conn, %{"id" => id}) do
    case Sessions.cancel(id) do
      :ok -> json(conn, %{ok: true})
      {:error, :not_found} -> conn |> put_status(404) |> json(%{error: "not running"})
    end
  end

  defp message(reason) when is_binary(reason), do: reason
  defp message(reason), do: inspect(reason)
end
