defmodule Swarm.Sessions.Session do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:id, :string, autogenerate: false}
  schema "sessions" do
    field :profile_name, :string
    field :trigger, :string, default: "ui"
    field :status, :string, default: "running"
    field :root, :string
    field :input, :string
    field :result, :string
    field :tokens, :integer, default: 0
    has_many :messages, Swarm.Sessions.Message
    timestamps(type: :utc_datetime_usec)
  end
end

defmodule Swarm.Sessions.Message do
  @moduledoc false
  use Ecto.Schema

  schema "session_messages" do
    belongs_to :session, Swarm.Sessions.Session, type: :string
    field :role, :string
    field :content, :string
    field :delivered, :boolean, default: true
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
