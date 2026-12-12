defmodule MDNote.Repo.Migrations.AddNoteEncryption do
  use Ecto.Migration

  def change do
    alter table(:notes) do
      add :key_envelope, :text
    end

    alter table(:attachments) do
      # Keep ownership through the note's stay in the recycle bin.
      add :private_note_id, :binary_id
    end

    create index(:attachments, [:private_note_id])
  end
end
