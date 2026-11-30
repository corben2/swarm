defmodule Swarm.TriggersTest do
  use Swarm.DataCase, async: false

  alias Swarm.{FakeLLM, Sessions, Triggers}

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end

  test "templates fill in payload fields" do
    payload = %{"pr" => %{"title" => "Fix auth", "number" => 42}, "labels" => ["a", "b"]}

    assert Triggers.render("Review PR {{payload.pr.number}}: {{ payload.pr.title }}", payload) ==
             "Review PR 42: Fix auth"

    assert Triggers.render("{{payload.labels.1}} {{payload.missing.x}}|", payload) == "b |"
    assert Triggers.render("{{payload.labels}}", payload) == ~s(["a","b"])
  end

  test "webhook triggers get a secret, and check it or a signature" do
    {:ok, trigger} =
      Triggers.create(%{
        name: "deploys",
        kind: "webhook",
        profile_name: "Worker",
        input_template: "x"
      })

    assert byte_size(trigger.secret) > 20
    body = ~s({"a":1})

    signature =
      "sha256=" <> Base.encode16(:crypto.mac(:hmac, :sha256, trigger.secret, body), case: :lower)

    assert Triggers.authorized?(trigger, [{"x-swarm-secret", trigger.secret}], body)
    assert Triggers.authorized?(trigger, [{"x-hub-signature-256", signature}], body)
    refute Triggers.authorized?(trigger, [{"x-hub-signature-256", signature}], body <> " ")
    refute Triggers.authorized?(trigger, [{"x-swarm-secret", "wrong"}], body)
    refute Triggers.authorized?(trigger, [], body)
  end

  test "schedules must be valid cron" do
    assert {:error, changeset} =
             Triggers.create(%{
               name: "nightly",
               kind: "schedule",
               profile_name: "Worker",
               input_template: "x",
               schedule: "every night"
             })

    assert %{schedule: [_]} = errors_on(changeset)
  end

  test "firing starts a task session with the rendered input and the payload in context" do
    test = self()

    FakeLLM.respond_with(fn request ->
      send(test, {:task, FakeLLM.last(request).content})
      FakeLLM.text("handled")
    end)

    {:ok, trigger} =
      Triggers.create(%{
        name: "issues",
        kind: "webhook",
        profile_name: "Worker",
        input_template: "Triage: {{payload.title}}"
      })

    assert {:ok, session} = Triggers.fire(trigger, %{"title" => "It's broken"})
    assert_receive {:task, "Triage: It's broken"}, 2_000
    assert eventually(fn -> Sessions.get(session.id).status == "finished" end)
    assert session.trigger == "webhook:issues"
    assert [%{status: "started", session_id: id}] = Triggers.runs(trigger.id)
    assert id == session.id
  end

  test "scheduled triggers fire when due, once" do
    FakeLLM.respond_with(fn _ -> FakeLLM.text("ran") end)

    {:ok, trigger} =
      Triggers.create(%{
        name: "hourly",
        kind: "schedule",
        profile_name: "Worker",
        input_template: "Check things",
        schedule: "0 * * * *"
      })

    created = trigger.inserted_at

    next_hour =
      created |> DateTime.add(3600) |> Map.merge(%{minute: 0, second: 0, microsecond: {0, 6}})

    assert [] = Triggers.fire_due(DateTime.add(created, 60))
    assert [{"hourly", {:ok, _}}] = Triggers.fire_due(DateTime.add(next_hour, 5))
    assert [] = Triggers.fire_due(DateTime.add(next_hour, 10))
  end
end
