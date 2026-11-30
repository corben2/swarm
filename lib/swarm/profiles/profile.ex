defmodule Swarm.Profiles.Profile do
  @moduledoc """
  A configured agent. Any profile can lead a session; what it can do
  depends on its tools and capabilities:

    * `tools` - built-in tools by name (see `Swarm.Profiles.builtin_tools/0`)
    * `mcp_servers` - MCP servers by name; their tools are added
    * `can_delegate` - may hand tasks to other agents and define new ones
    * `delegates` - which profiles it may hand tasks to (empty means any)
    * `can_write_workflows` - may write and run workflows (Sluices)

  `mode` is how a session of this profile runs: `chat` waits for the person
  after each answer, `task` stops at its first answer. When a profile runs
  as a sub-agent it always runs as a task.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @name_format ~r/^[A-Za-z][A-Za-z0-9_-]{0,63}$/

  schema "profiles" do
    field :name, :string
    field :description, :string, default: ""
    field :system_prompt, :string
    field :model, :string
    field :mode, :string, default: "chat"
    field :tools, Swarm.JSON, default: []
    field :mcp_servers, Swarm.JSON, default: []
    field :delegates, Swarm.JSON, default: []
    field :can_delegate, :boolean, default: false
    field :can_write_workflows, :boolean, default: false
    field :root, :string
    field :max_turns, :integer, default: 25
    field :max_tokens, :integer
    field :created_by, :string, default: "person"
    timestamps(type: :utc_datetime_usec)
  end

  @fields ~w(name description system_prompt model mode tools mcp_servers delegates can_delegate
             can_write_workflows root max_turns max_tokens created_by)a

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, @fields)
    |> then(
      &if(get_field(&1, :description) == nil, do: put_change(&1, :description, ""), else: &1)
    )
    |> drop_blank(:tools)
    |> drop_blank(:mcp_servers)
    |> drop_blank(:delegates)
    |> update_change(:model, &blank_to_nil/1)
    |> update_change(:root, &blank_to_nil/1)
    |> validate_required([:name, :system_prompt])
    |> validate_format(:name, @name_format,
      message: "use letters, digits, - and _, starting with a letter"
    )
    |> validate_length(:description, max: 1000)
    |> validate_inclusion(:mode, ~w(chat task))
    |> validate_inclusion(:created_by, ~w(person agent))
    |> validate_number(:max_turns, greater_than: 0, less_than_or_equal_to: 500)
    |> validate_number(:max_tokens, greater_than: 0)
    |> validate_string_list(:tools)
    |> validate_change(:tools, fn :tools, tools ->
      case Enum.reject(List.wrap(tools), &(&1 in Swarm.Profiles.builtin_tools())) do
        [] -> []
        unknown -> [tools: "has unknown tools: #{Enum.join(unknown, ", ")}"]
      end
    end)
    |> validate_string_list(:mcp_servers)
    |> validate_string_list(:delegates)
    |> unique_constraint(:name)
  end

  # Forms send "" so a list with nothing selected still arrives.
  defp drop_blank(changeset, field) do
    update_change(changeset, field, fn
      list when is_list(list) -> Enum.reject(list, &(&1 == ""))
      other -> other
    end)
  end

  defp blank_to_nil(value) when is_binary(value) do
    if String.trim(value) == "", do: nil, else: String.trim(value)
  end

  defp blank_to_nil(value), do: value

  defp validate_string_list(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_list(value) and Enum.all?(value, &is_binary/1),
        do: [],
        else: [{field, "must be a list of names"}]
    end)
  end
end
