defmodule Swarm.Triggers do
  @moduledoc """
  Triggers: webhooks and schedules that start sessions. See
  `Swarm.Triggers.Trigger`.

  A triggered session runs its profile as a task (there's no person to chat
  with), with the trigger's project root, and the webhook payload in its
  context.
  """

  import Ecto.Query

  alias Swarm.Repo
  alias Swarm.Triggers.{Run, Trigger}

  def list, do: Repo.all(from t in Trigger, order_by: t.name)
  def get(id), do: Repo.get(Trigger, id)
  def get_by_name(name), do: Repo.get_by(Trigger, name: name)
  def change(trigger \\ %Trigger{}, attrs \\ %{}), do: Trigger.changeset(trigger, attrs)
  def create(attrs), do: %Trigger{} |> Trigger.changeset(attrs) |> Repo.insert()
  def update(trigger, attrs), do: trigger |> Trigger.changeset(attrs) |> Repo.update()
  def delete(trigger), do: Repo.delete(trigger)

  def runs(trigger_id, limit \\ 20) do
    Repo.all(
      from r in Run, where: r.trigger_id == ^trigger_id, order_by: [desc: r.id], limit: ^limit
    )
  end

  @doc "Makes a new secret for a webhook trigger."
  def rotate_secret(%Trigger{} = trigger) do
    trigger
    |> Ecto.Changeset.change(
      secret: Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    )
    |> Repo.update()
  end

  @doc """
  Checks a webhook call's credentials: an `x-swarm-secret` header equal to
  the trigger's secret, or an `x-hub-signature-256` header with the
  HMAC-SHA256 of the raw body (as GitHub sends).
  """
  def authorized?(%Trigger{secret: secret}, headers, raw_body) when is_binary(secret) do
    cond do
      given = header(headers, "x-swarm-secret") ->
        Plug.Crypto.secure_compare(given, secret)

      signature = header(headers, "x-hub-signature-256") ->
        expected =
          "sha256=" <> Base.encode16(:crypto.mac(:hmac, :sha256, secret, raw_body), case: :lower)

        Plug.Crypto.secure_compare(signature, expected)

      true ->
        false
    end
  end

  def authorized?(_trigger, _headers, _raw_body), do: false

  defp header(headers, name) do
    Enum.find_value(headers, fn {key, value} -> if String.downcase(key) == name, do: value end)
  end

  @doc "Starts a session for `trigger` with `payload`, and records the run."
  def fire(%Trigger{} = trigger, payload \\ %{}, fired_at \\ DateTime.utc_now()) do
    input = render(trigger.input_template, payload)

    result =
      Swarm.Sessions.start(trigger.profile_name, input,
        trigger: "#{trigger.kind}:#{trigger.name}",
        root: trigger.root,
        mode: "task",
        context: %{trigger: trigger.name, payload: payload}
      )

    {status, session_id, error} =
      case result do
        {:ok, session} ->
          {"started", session.id, nil}

        {:error, reason} ->
          {"failed", nil, if(is_binary(reason), do: reason, else: inspect(reason))}
      end

    Repo.insert!(%Run{
      trigger_id: trigger.id,
      session_id: session_id,
      payload: encode(payload),
      status: status,
      error: error
    })

    trigger |> Ecto.Changeset.change(last_fired_at: fired_at) |> Repo.update!()
    result
  end

  @doc """
  Fills in `{{payload}}` and `{{payload.path.to.field}}` from `payload`.
  Missing fields become empty; maps and lists become JSON.
  """
  def render(template, payload) do
    Regex.replace(~r/\{\{\s*payload((?:\.[A-Za-z0-9_-]+)*)\s*\}\}/, template, fn _, path ->
      keys = path |> String.split(".", trim: true)
      payload |> dig(keys) |> to_text()
    end)
  end

  defp dig(value, []), do: value

  defp dig(value, [key | rest]) when is_map(value) do
    dig(Map.get(value, key) || Map.get(value, safe_atom(key)), rest)
  end

  defp dig(value, [key | rest]) when is_list(value) do
    case Integer.parse(key) do
      {index, ""} -> dig(Enum.at(value, index), rest)
      _ -> nil
    end
  end

  defp dig(_value, _keys), do: nil

  defp safe_atom(key) do
    String.to_existing_atom(key)
  rescue
    ArgumentError -> nil
  end

  defp to_text(nil), do: ""
  defp to_text(value) when is_binary(value), do: value
  defp to_text(value) when is_map(value) or is_list(value), do: encode(value)
  defp to_text(value), do: to_string(value)

  defp encode(payload) do
    case Jason.encode(payload) do
      {:ok, json} -> json
      {:error, _} -> inspect(payload)
    end
  end

  @doc false
  # Fires scheduled triggers that are due at `now`. Called by the scheduler.
  def fire_due(now \\ DateTime.utc_now()) do
    for trigger <- Repo.all(from t in Trigger, where: t.kind == "schedule" and t.enabled),
        due?(trigger, now) do
      {trigger.name, fire(trigger, %{"scheduled_at" => DateTime.to_iso8601(now)}, now)}
    end
  end

  # Due if a scheduled minute has come since it last fired (or was created).
  # The search starts a minute later, so the minute it fired in doesn't count.
  defp due?(trigger, now) do
    with {:ok, cron} <- Crontab.CronExpression.Parser.parse(trigger.schedule),
         from = trigger.last_fired_at || trigger.inserted_at,
         from = from |> DateTime.to_naive() |> NaiveDateTime.add(60),
         {:ok, next} <- Crontab.Scheduler.get_next_run_date(cron, from) do
      NaiveDateTime.compare(next, DateTime.to_naive(now)) != :gt
    else
      _ -> false
    end
  end
end
