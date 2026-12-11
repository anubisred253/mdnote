defmodule MDNote.Repo.Migrations.CreateCoreLibrary do
  use Ecto.Migration

  def change do
    execute(
      """
      CREATE TABLE users (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        username TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        inserted_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
      """,
      "DROP TABLE users"
    )

    create table(:sessions, primary_key: false) do
      add :token_hash, :binary, primary_key: true
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :expires_at, :utc_datetime, null: false
    end

    create index(:sessions, [:expires_at])

    create table(:notebooks, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :parent_id, references(:notebooks, type: :binary_id, on_delete: :restrict)
      add :name, :text, null: false
      add :relative_path, :text, null: false
      add :path_key, :text, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:notebooks, [:path_key])
    create index(:notebooks, [:parent_id])

    create table(:notes, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :notebook_id, references(:notebooks, type: :binary_id, on_delete: :restrict),
        null: false

      add :title, :text, null: false
      add :relative_path, :text, null: false
      add :path_key, :text, null: false
      add :excerpt, :text, null: false
      add :revision, :integer, null: false
      add :content_hash, :text, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:notes, [:path_key])
    create index(:notes, [:notebook_id, :updated_at])

    create table(:library_operations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :filesystem, :map, null: false
      add :mutations, :map, null: false
      add :state, :text, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end
  end
end
