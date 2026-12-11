import Config

config :mdnote, :recover_on_startup, false

config :mdnote, MDNote.Repo,
  database: Path.expand("../data/stage0-test.sqlite3", __DIR__),
  pool: Ecto.Adapters.SQL.Sandbox

config :mdnote, MDNoteWeb.Endpoint, secret_key_base: String.duplicate("mdnote-stage0-test-", 4)

config :logger, level: :warning
