defmodule Swarm.Triggers.Trigger do
  @moduledoc """
  Starts a session of a profile when something happens: a webhook call, or
  a schedule (cron, in UTC). `input_template` becomes the agent's task;
  `{{payload.some.field}}` is replaced from the webhook's JSON payload, and
  `{{payload}}` with all of it.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "triggers" do
    field :name, :string
    field :kind, :string
    field :profile_name, :string
    field :input_template, :string
    field :secret, :string, redact: true
    field :schedule, :string
    field :root, :string
    field :enabled, :boolean, default: true
    field :last_fired_at, :utc_datetime_usec
    has_many :runs, Swarm.Triggers.Run
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(trigger, attrs) do
    trigger
    |> cast(attrs, [:name, :kind, :profile_name, :input_template, :schedule, :root, :enabled],
      empty_values: []
    )
    |> update_change(:root, &blank_to_nil/1)
    |> update_change(:schedule, &blank_to_nil/1)
    |> validate_required([:name, :kind, :profile_name, :input_template])
    |> validate_format(:name, ~r/^[a-z0-9][a-z0-9_-]{0,99}$/,
      message: "use lowercase letters, digits, - and _ (it's part of the webhook URL)"
    )
    |> validate_inclusion(:kind, ~w(webhook schedule))
    |> validate_schedule()
    |> put_secret()
    |> unique_constraint(:name)
  end

  defp validate_schedule(changeset) do
    case {get_field(changeset, :kind), get_field(changeset, :schedule)} do
      {"schedule", nil} ->
        add_error(changeset, :schedule, "is required for a scheduled trigger")

      {"schedule", cron} ->
        case Crontab.CronExpression.Parser.parse(cron) do
          {:ok, _} ->
            changeset

          {:error, message} ->
            add_error(changeset, :schedule, "isn't a valid cron expression: #{message}")
        end

      _ ->
        changeset
    end
  end

  # Webhook triggers get a secret when they're created.
  defp put_secret(changeset) do
    if get_field(changeset, :kind) == "webhook" and get_field(changeset, :secret) == nil,
      do:
        put_change(
          changeset,
          :secret,
          Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
        ),
      else: changeset
  end

  defp blank_to_nil(value) when is_binary(value),
    do: if(String.trim(value) == "", do: nil, else: String.trim(value))

  defp blank_to_nil(value), do: value
end

defmodule Swarm.Triggers.Run do
  @moduledoc false
  use Ecto.Schema

  schema "trigger_runs" do
    belongs_to :trigger, Swarm.Triggers.Trigger
    field :session_id, :string
    field :payload, :string
    field :status, :string
    field :error, :string
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
