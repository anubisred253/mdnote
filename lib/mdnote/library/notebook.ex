defmodule MDNote.Library.Notebook do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "notebooks" do
    field :parent_id, :binary_id
    field :name, :string
    field :relative_path, :string
    field :path_key, :string
    timestamps()
  end
end
