defmodule MDNote.Repo do
  use Ecto.Repo, otp_app: :mdnote, adapter: Ecto.Adapters.SQLite3
end
