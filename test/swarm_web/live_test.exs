defmodule SwarmWeb.LiveTest do
  use SwarmWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Swarm.{FakeLLM, Profiles, Sessions, Triggers}

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end

  test "start a chat from the sessions page, then talk to the agent", %{conn: conn} do
    FakeLLM.respond_with(fn request ->
      FakeLLM.text("you said: " <> FakeLLM.last(request).content)
    end)

    {:ok, view, html} = live(conn, ~p"/")
    assert html =~ "Start a session"

    {:error, {:live_redirect, %{to: "/sessions/" <> id}}} =
      view
      |> form("form", %{"profile" => "Lead", "root" => "", "message" => "hello"})
      |> render_submit()

    {:ok, view, _html} = live(conn, ~p"/sessions/#{id}")
    assert eventually(fn -> render(view) =~ "you said: hello" end)

    view |> form("form", %{"text" => "and again"}) |> render_submit()
    assert eventually(fn -> render(view) =~ "you said: and again" end)

    # The tree shows the session's agent, and selecting it shows its conversation.
    assert render(view) =~ "Lead"

    assert view |> element("button[phx-click='select'][phx-value-node='#{id}']") |> render_click() =~
             "Agent: Lead"

    view |> element("button[phx-click='cancel']") |> render_click()
    assert eventually(fn -> Sessions.get(id).status == "cancelled" end)

    {:ok, _view, html} = live(conn, ~p"/")
    assert html =~ "hello"
  end

  test "create and edit an agent", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/profiles")
    assert html =~ "SecurityReviewer"

    {:ok, view, _html} = live(conn, ~p"/profiles/new")

    view
    |> form("form", %{
      "profile" => %{
        "name" => "Docs",
        "description" => "Writes docs",
        "system_prompt" => "You write documentation.",
        "mode" => "task",
        "max_turns" => "10",
        "tools" => ["", "files"],
        "can_write_workflows" => "true"
      }
    })
    |> render_submit()

    assert {:ok, %{tools: ["files"], can_write_workflows: true, mode: "task"}} =
             Profiles.get_by_name("Docs")

    # Unchecking every tool clears the list.
    {:ok, profile} = Profiles.get_by_name("Docs")
    {:ok, view, _html} = live(conn, ~p"/profiles/#{profile.id}/edit")
    view |> form("form", %{"profile" => %{"tools" => [""]}}) |> render_submit()
    assert {:ok, %{tools: []}} = Profiles.get_by_name("Docs")

    {:ok, view, _html} = live(conn, ~p"/profiles/new")

    html =
      view
      |> form("form", %{"profile" => %{"name" => "bad name", "system_prompt" => "x"}})
      |> render_change()

    assert html =~ "use letters, digits"
  end

  test "create a webhook trigger and fire it", %{conn: conn} do
    FakeLLM.respond_with(fn _ -> FakeLLM.text("done") end)

    {:ok, view, _html} = live(conn, ~p"/triggers/new")

    view
    |> form("form", %{
      "trigger" => %{
        "name" => "alerts",
        "kind" => "webhook",
        "profile_name" => "Worker",
        "input_template" => "Look at {{payload}}"
      }
    })
    |> render_submit()

    trigger = Triggers.get_by_name("alerts")
    {:ok, view, html} = live(conn, ~p"/triggers/#{trigger.id}")
    assert html =~ "/hooks/alerts"
    refute html =~ trigger.secret
    assert view |> element("button", "Show") |> render_click() =~ trigger.secret

    {:error, {:live_redirect, %{to: "/sessions/" <> id}}} =
      view |> element("button", "Fire now") |> render_click()

    assert eventually(fn -> Sessions.get(id).status == "finished" end)
  end

  test "add an MCP server and test its connection", %{conn: conn} do
    server = Path.expand("../support/fake_mcp_server.py", __DIR__)
    on_exit(fn -> Swarm.MCP.disconnect("fake") end)

    {:ok, view, _html} = live(conn, ~p"/mcp/new")

    view
    |> form("form", %{
      "server" => %{
        "name" => "fake",
        "transport" => "stdio",
        "command" => "python3",
        "args" => server,
        "env" => "TOKEN=abc"
      }
    })
    |> render_submit()

    saved = Swarm.MCP.get_by_name("fake")
    assert saved.args == [server]
    assert saved.env == %{"TOKEN" => "abc"}

    {:ok, view, html} = live(conn, ~p"/mcp/#{saved.id}/edit")
    refute html =~ "abc"
    assert view |> element("button", "Test connection") |> render_click() =~ "echo"

    # Saving with the env field empty keeps the saved variables.
    view |> form("form", %{"server" => %{"env" => ""}}) |> render_submit()
    assert Swarm.MCP.get_by_name("fake").env == %{"TOKEN" => "abc"}
  end

  test "workflows are listed with their versions", %{conn: conn} do
    source = ~S"""
    def init(_), do: {:next, {:a, {Actions, :agent, ["Worker", "x"]}}, nil}
    def handle_output(_, _), do: :stop
    """

    {:ok, _} = Swarm.Workflows.save("demo", "A demo", source)
    {:ok, _} = Swarm.Workflows.save("demo", "A demo, again", source)

    {:ok, _view, html} = live(conn, ~p"/workflows")
    assert html =~ "demo" and html =~ "v2"

    {:ok, view, html} = live(conn, ~p"/workflows/demo")
    assert html =~ "handle_output"
    assert view |> element("button", "v1") |> render_click() =~ "handle_output"
  end

  describe "with a password" do
    setup do
      Application.put_env(:swarm, :password, "hunter2")
      on_exit(fn -> Application.delete_env(:swarm, :password) end)
    end

    test "pages need logging in", %{conn: conn} do
      assert redirected_to(get(conn, ~p"/")) == "/login"
      assert {:error, {:redirect, %{to: "/login"}}} = live(conn, ~p"/profiles")

      bad = post(build_conn(), ~p"/login", %{"password" => "nope"})
      assert html_response(bad, 401) =~ "not the password"

      conn = post(build_conn(), ~p"/login", %{"password" => "hunter2"})
      assert redirected_to(conn) == "/"
      assert {:ok, _view, _html} = live(recycle(conn), ~p"/profiles")
    end
  end
end
