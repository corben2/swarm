defmodule Swarm.MCPTest do
  use Swarm.DataCase, async: false

  alias Swarm.{FakeLLM, MCP, Profiles, Sessions}

  @fake_server Path.expand("support/fake_mcp_server.py", __DIR__)

  setup do
    on_exit(fn -> for s <- ~w(local remote broken), do: MCP.disconnect(s) end)

    {:ok, _} =
      MCP.create(%{name: "local", transport: "stdio", command: "python3", args: [@fake_server]})

    :ok
  end

  test "a stdio server's tools become agent tools" do
    assert {:ok, [%{"name" => "echo"}, %{"name" => "fail"}]} = MCP.list_tools("local")

    assert [
             %{
               name: "local__echo",
               params: %{"type" => "object"},
               call: {MCP, :call, ["local", "echo"]}
             },
             %{name: "local__fail"}
           ] =
             MCP.tools(["local"])

    assert {:ok, "echo: hi"} = MCP.call("local", "echo", %{"text" => "hi"}, %{})
    assert {:error, "it failed"} = MCP.call("local", "fail", %{}, %{})
  end

  test "an HTTP server works too, with its headers" do
    {:ok, bandit} =
      Bandit.start_link(plug: Swarm.FakeMCPHTTP, port: 0, ip: :loopback, startup_log: false)

    {:ok, {_ip, port}} = ThousandIsland.listener_info(bandit)

    {:ok, _} =
      MCP.create(%{
        name: "remote",
        transport: "http",
        url: "http://127.0.0.1:#{port}/mcp",
        headers: %{"authorization" => "Bearer secret"}
      })

    assert [%{name: "remote__echo"}] = MCP.tools(["remote"])
    assert {:ok, "http echo: there"} = MCP.call("remote", "echo", %{"text" => "there"}, %{})
  end

  test "a server that can't be reached is skipped" do
    {:ok, _} =
      MCP.create(%{name: "broken", transport: "stdio", command: "definitely-not-a-command-xyz"})

    assert MCP.tools(["broken", "local"]) |> Enum.map(& &1.name) == ["local__echo", "local__fail"]
    assert {:error, _} = MCP.list_tools("nope")
  end

  test "an agent whose profile lists a server can use its tools" do
    {:ok, _} =
      Profiles.create(%{
        name: "Echoer",
        system_prompt: "You echo.",
        mode: "task",
        mcp_servers: ["local"]
      })

    FakeLLM.respond_with(fn request ->
      case FakeLLM.last(request) do
        %{role: :user} -> FakeLLM.calls([{"c", "local__echo", %{"text" => "from the agent"}}])
        %{role: :tool, content: content} -> FakeLLM.text(content)
      end
    end)

    {:ok, session} = Sessions.start("Echoer", "echo something")

    assert Enum.any?(1..200, fn _ ->
             Process.sleep(10)
             Sessions.get(session.id).status == "finished"
           end)

    assert Sessions.get(session.id).result == "echo: from the agent"
  end

  test "server credentials aren't in the agent's config" do
    {:ok, _} =
      MCP.create(%{
        name: "remote",
        transport: "http",
        url: "http://127.0.0.1:1/mcp",
        headers: %{"authorization" => "Bearer secret"}
      })

    {:ok, profile} =
      Profiles.create(%{name: "Remote", system_prompt: "x", mcp_servers: ["local"]})

    refute inspect(Profiles.agent_config(profile, %{})) =~ "secret"
  end

  test "servers are validated" do
    assert {:error, changeset} = MCP.create(%{name: "Bad Name", transport: "stdio"})
    assert %{name: [_], command: ["can't be blank"]} = errors_on(changeset)

    assert {:error, changeset} = MCP.create(%{name: "web", transport: "http", url: "ftp://x"})
    assert %{url: [_]} = errors_on(changeset)
  end
end
