defmodule MDNote.Repo.Migrations.AddTrashAndFavorites do
  use Ecto.Migration

  def change do
    alter table(:notes) do
      add :favorite, :boolean, null: false, default: false
    end

    create index(:notes, [:favorite, :updated_at])

    create table(:trash_entries, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :kind, :text, null: false
      add :original_path, :text, null: false
      add :manifest, :map, null: false
      add :fingerprint, :text, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:trash_entries, [:inserted_at])
  end
end
