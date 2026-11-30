defmodule SwarmWeb.APITest do
  use SwarmWeb.ConnCase, async: false

  alias Swarm.{FakeLLM, Triggers}

  setup do
    Application.put_env(:swarm, :api_token, "test-token")
    on_exit(fn -> Application.delete_env(:swarm, :api_token) end)

    FakeLLM.respond_with(fn request ->
      FakeLLM.text("echo: " <> FakeLLM.last(request).content)
    end)

    :ok
  end

  defp authed(conn), do: put_req_header(conn, "authorization", "Bearer test-token")

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end

  test "starts a session, shows it, and takes messages", %{conn: conn} do
    conn = conn |> authed() |> post("/api/sessions", %{profile: "Lead", input: "hello"})
    assert %{"id" => id} = json_response(conn, 201)

    assert eventually(fn -> Swarm.Sessions.get(id).status == "waiting" end)

    conn = build_conn() |> authed() |> post("/api/sessions/#{id}/messages", %{text: "again"})
    assert json_response(conn, 202)

    assert eventually(fn -> length(Swarm.Sessions.messages(id)) == 4 end)
    conn = build_conn() |> authed() |> get("/api/sessions/#{id}")

    assert %{"status" => "waiting", "messages" => messages, "trigger" => "api"} =
             json_response(conn, 200)

    assert List.last(messages)["content"] == "echo: again"

    conn = build_conn() |> authed() |> post("/api/sessions/#{id}/cancel")
    assert json_response(conn, 200)
  end

  test "needs the token", %{conn: conn} do
    assert json_response(post(conn, "/api/sessions", %{profile: "Lead"}), 401)

    Application.delete_env(:swarm, :api_token)
    assert json_response(post(build_conn(), "/api/sessions", %{profile: "Lead"}), 404)
  end

  test "reports a bad profile", %{conn: conn} do
    conn = conn |> authed() |> post("/api/sessions", %{profile: "Nobody", input: "hi"})
    assert %{"error" => "no agent named \"Nobody\""} = json_response(conn, 422)
  end

  test "webhooks start sessions when the signature checks out", %{conn: conn} do
    {:ok, trigger} =
      Triggers.create(%{
        name: "gh",
        kind: "webhook",
        profile_name: "Worker",
        input_template: "PR: {{payload.title}}"
      })

    body = Jason.encode!(%{title: "Add tests"})

    signature =
      "sha256=" <> Base.encode16(:crypto.mac(:hmac, :sha256, trigger.secret, body), case: :lower)

    conn =
      conn
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-hub-signature-256", signature)
      |> post("/hooks/gh", body)

    assert %{"session_id" => id} = json_response(conn, 202)
    assert eventually(fn -> Swarm.Sessions.get(id).result == "echo: PR: Add tests" end)

    bad =
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> put_req_header("x-hub-signature-256", "sha256=nope")
      |> post("/hooks/gh", body)

    assert json_response(bad, 401)
    assert json_response(post(build_conn(), "/hooks/missing", %{}), 404)
  end
end
