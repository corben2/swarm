defmodule Swarm.JSON do
  @moduledoc """
  An Ecto type for lists and maps, stored as JSON text so it works on every
  database (no Postgres arrays or jsonb).
  """

  use Ecto.Type

  def type, do: :string

  def cast(value) when is_list(value) or is_map(value), do: {:ok, value}
  def cast(_value), do: :error

  def dump(value) when is_list(value) or is_map(value), do: Jason.encode(value)
  def dump(_value), do: :error

  def load(nil), do: {:ok, nil}
  def load(json) when is_binary(json), do: Jason.decode(json)
end
