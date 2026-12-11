import Config

config :mdnote, MDNote.Repo, database: Path.expand("../data/stage0-dev.sqlite3", __DIR__)

config :mdnote, MDNoteWeb.Endpoint,
  check_origin: false,
  secret_key_base: String.duplicate("mdnote-stage0-dev-", 4)
