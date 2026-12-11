defmodule MDNote.Accounts.User do
  use Ecto.Schema

  @primary_key {:id, :id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "users" do
    field :username, :string
    field :password_hash, :string, redact: true
    timestamps()
  end
end
