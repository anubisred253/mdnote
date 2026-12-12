defmodule MDNote.Library.Note do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "notes" do
    field :notebook_id, :binary_id
    field :title, :string
    field :relative_path, :string
    field :path_key, :string
    field :excerpt, :string
    field :revision, :integer
    field :content_hash, :string
    field :favorite, :boolean, default: false
    field :key_envelope, :string, redact: true
    timestamps()
  end
end
