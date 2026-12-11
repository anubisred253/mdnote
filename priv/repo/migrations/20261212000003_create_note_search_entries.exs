defmodule MDNote.Repo.Migrations.CreateNoteSearchEntries do
  use Ecto.Migration

  def change do
    # A derived row can lag a committed note while the journal retries indexing.
    create table(:note_search_entries, primary_key: false) do
      add :note_id, :binary_id, primary_key: true
      add :title_folded, :text, null: false
      add :body_folded, :text, null: false
      add :content_hash, :text, null: false
      add :indexed, :boolean, null: false
    end
  end
end
