defmodule Swarm.Repo.Migrations.AddSluiceJournal do
  use Ecto.Migration

  def up, do: Sluice.Ecto.Migration.up()
  def down, do: Sluice.Ecto.Migration.down()
end
