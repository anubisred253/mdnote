defmodule MDNote.Accounts.Session do
  use Ecto.Schema

  @primary_key {:token_hash, :binary, autogenerate: false}

  schema "sessions" do
    field :user_id, :id
    field :expires_at, :utc_datetime
  end
end
