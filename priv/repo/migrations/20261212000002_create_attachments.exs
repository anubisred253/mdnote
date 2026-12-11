defmodule MDNote.Repo.Migrations.CreateAttachments do
  use Ecto.Migration

  def change do
    create table(:attachments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :original_name, :text, null: false
      add :relative_path, :text, null: false
      add :mime_type, :text, null: false
      add :size, :integer, null: false
      add :content_hash, :text, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:attachments, [:relative_path])

    create table(:note_attachments, primary_key: false) do
      add :note_id, references(:notes, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :attachment_id, references(:attachments, type: :binary_id, on_delete: :restrict),
        primary_key: true
    end

    create index(:note_attachments, [:attachment_id])
  end
end
