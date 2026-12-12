import Config

config :mdnote, ecto_repos: [MDNote.Repo]
config :mdnote, :stage0_routes, config_env() != :prod
config :mdnote, :data_dir, Path.expand("../data/library-#{config_env()}", __DIR__)

config :mdnote, MDNote.Repo,
  pool_size: 1,
  synchronous: :full,
  foreign_keys: :on,
  secure_delete: :on,
  log: false

config :mdnote, MDNoteWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  url: [host: "localhost"],
  http: [ip: {127, 0, 0, 1}, port: 4000],
  render_errors: [formats: [json: MDNoteWeb.ErrorJSON], layout: false]

config :phoenix, :json_library, Jason
config :mdex_native, use_legacy_artifacts: true

config :phoenix, :filter_parameters, [
  "password",
  "confirmation",
  "unlock",
  "content",
  "csrf_token",
  "token",
  "q",
  "paths",
  "files"
]

import_config "#{config_env()}.exs"
