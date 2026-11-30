defmodule Swarm.Workflows.Workflow do
  @moduledoc false
  use Ecto.Schema

  schema "workflows" do
    field :name, :string
    field :description, :string
    field :source, :string
    field :code, :string
    field :version, :integer, default: 1
    has_many :versions, Swarm.Workflows.Version
    timestamps(type: :utc_datetime_usec)
  end
end

defmodule Swarm.Workflows.Version do
  @moduledoc false
  use Ecto.Schema

  schema "workflow_versions" do
    belongs_to :workflow, Swarm.Workflows.Workflow
    field :version, :integer
    field :source, :string
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
