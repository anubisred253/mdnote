defmodule MDNote.Library.Operation do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "library_operations" do
    field :filesystem, :map
    field :mutations, :map
    field :state, :string
    timestamps()
  end
end
