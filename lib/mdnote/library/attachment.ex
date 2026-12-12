defmodule MDNote.Library.Attachment do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "attachments" do
    field :original_name, :string
    field :relative_path, :string
    field :mime_type, :string
    field :size, :integer
    field :content_hash, :string
    field :private_note_id, :binary_id
    timestamps()
  end
end

defmodule MDNote.Library.NoteAttachment do
  use Ecto.Schema

  @primary_key false
  schema "note_attachments" do
    field :note_id, :binary_id, primary_key: true
    field :attachment_id, :binary_id, primary_key: true
  end
end
