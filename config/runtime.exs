import Config

if data_dir = System.get_env("DATA_DIR") do
  config :mdnote, :data_dir, data_dir
end

if database = System.get_env("DATABASE_PATH") do
  config :mdnote, MDNote.Repo, database: database
end

if config_env() == :prod do
  config :mdnote, :data_dir, System.fetch_env!("DATA_DIR")
  config :mdnote, MDNote.Repo, database: System.fetch_env!("DATABASE_PATH")

  public_url = System.get_env("MDNOTE_PUBLIC_URL", "http://localhost:8780")

  case URI.new(public_url) do
    {:ok, %URI{scheme: scheme, host: host, port: port} = url}
    when scheme in ["http", "https"] and is_binary(host) and host != "" and
           port in 1..65_535 and url.path in [nil, "/"] and is_nil(url.query) and
           is_nil(url.fragment) and is_nil(url.userinfo) ->
      config :mdnote, :secure_cookies, scheme == "https"
      config :mdnote, MDNoteWeb.Endpoint, url: [host: host, scheme: scheme, port: port]

    _ ->
      raise "MDNOTE_PUBLIC_URL must be an HTTP or HTTPS origin, such as http://localhost:8780"
  end

  secret = System.fetch_env!("SECRET_KEY_BASE")

  if byte_size(secret) < 64 do
    raise "SECRET_KEY_BASE must contain at least 64 bytes"
  end

  config :mdnote, MDNoteWeb.Endpoint,
    server: System.get_env("PHX_SERVER") == "true",
    http: [ip: {0, 0, 0, 0}, port: String.to_integer(System.get_env("PORT", "4000"))],
    secret_key_base: secret
else
  if port = System.get_env("PORT") do
    config :mdnote, MDNoteWeb.Endpoint, http: [ip: {127, 0, 0, 1}, port: String.to_integer(port)]
  end
end
