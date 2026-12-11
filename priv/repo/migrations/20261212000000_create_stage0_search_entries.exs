defmodule MDNote.Repo.Migrations.CreateStage0SearchEntries do
  use Ecto.Migration

  def change do
    create table(:stage0_search_entries, primary_key: false) do
      add :id, :text, primary_key: true
      add :title, :text, null: false
      add :body, :text, null: false
    end
  end
end
