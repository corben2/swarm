defmodule Swarm.Repo.Migrations.CreateSwarmTables do
  use Ecto.Migration

  # Portable across Ecto's SQL adapters: bounded strings where columns are
  # indexed, :text for long content, lists and maps as JSON text.
  def change do
    create table(:profiles) do
      add :name, :string, size: 64, null: false
      add :description, :string, size: 1000, null: false, default: ""
      add :system_prompt, :text, null: false
      add :model, :string
      add :mode, :string, size: 16, null: false, default: "chat"
      add :tools, :text, null: false, default: "[]"
      add :mcp_servers, :text, null: false, default: "[]"
      add :delegates, :text, null: false, default: "[]"
      add :can_delegate, :boolean, null: false, default: false
      add :can_write_workflows, :boolean, null: false, default: false
      add :root, :string, size: 1000
      add :max_turns, :integer, null: false, default: 25
      add :max_tokens, :integer
      add :created_by, :string, size: 16, null: false, default: "person"
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:profiles, [:name])

    create table(:workflows) do
      add :name, :string, size: 64, null: false
      add :description, :string, size: 1000, null: false
      add :source, :text, null: false
      add :code, :text, null: false
      add :version, :integer, null: false, default: 1
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:workflows, [:name])

    create table(:workflow_versions) do
      add :workflow_id, references(:workflows, on_delete: :delete_all), null: false
      add :version, :integer, null: false
      add :source, :text, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:workflow_versions, [:workflow_id])

    create table(:sessions, primary_key: false) do
      add :id, :string, size: 450, primary_key: true
      add :profile_name, :string, size: 64, null: false
      add :trigger, :string, size: 200, null: false, default: "ui"
      add :status, :string, size: 32, null: false, default: "running"
      add :root, :string, size: 1000
      add :input, :text
      add :result, :text
      add :tokens, :integer, null: false, default: 0
      timestamps(type: :utc_datetime_usec)
    end

    create index(:sessions, [:status])
    create index(:sessions, [:inserted_at])

    create table(:session_messages) do
      add :session_id, references(:sessions, type: :string, on_delete: :delete_all), null: false
      add :role, :string, size: 16, null: false
      add :content, :text, null: false
      add :delivered, :boolean, null: false, default: true
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:session_messages, [:session_id])

    create table(:mcp_servers) do
      add :name, :string, size: 64, null: false
      add :transport, :string, size: 16, null: false
      add :command, :string, size: 1000
      add :args, :text, null: false, default: "[]"
      add :env, :text, null: false, default: "{}"
      add :url, :string, size: 2000
      add :headers, :text, null: false, default: "{}"
      add :enabled, :boolean, null: false, default: true
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:mcp_servers, [:name])

    create table(:triggers) do
      add :name, :string, size: 100, null: false
      add :kind, :string, size: 16, null: false
      add :profile_name, :string, size: 64, null: false
      add :input_template, :text, null: false
      add :secret, :string, size: 200
      add :schedule, :string, size: 200
      add :root, :string, size: 1000
      add :enabled, :boolean, null: false, default: true
      add :last_fired_at, :utc_datetime_usec
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:triggers, [:name])

    create table(:trigger_runs) do
      add :trigger_id, references(:triggers, on_delete: :delete_all), null: false
      add :session_id, :string, size: 450
      add :payload, :text
      add :status, :string, size: 32, null: false
      add :error, :text
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:trigger_runs, [:trigger_id])
  end
end
