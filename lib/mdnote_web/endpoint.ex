defmodule MDNoteWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :mdnote

  @content_security "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " <>
                      "img-src 'self' data: blob:; font-src 'self' data:; object-src 'none'; " <>
                      "frame-src 'none'; frame-ancestors 'none'; form-action 'self'; base-uri 'self'"

  plug :security_headers

  plug Plug.Static,
    at: "/",
    from: :mdnote,
    only: ~w(assets vditor favicon.ico)

  plug Plug.RequestId

  plug Plug.Telemetry,
    event_prefix: [:phoenix, :endpoint],
    log: {__MODULE__, :request_log_level, []}

  plug :fetch_query_params

  @session Plug.Session.init(
             store: :cookie,
             key: "_mdnote_session",
             signing_salt: "mdnote-sign-v1",
             encryption_salt: "mdnote-encrypt-v1",
             http_only: true,
             same_site: "Lax",
             max_age: MDNote.Accounts.session_seconds()
           )

  plug :session
  plug MDNoteWeb.Router

  def request_log_level(%Plug.Conn{path_info: ["library", "private" | _]}), do: false
  def request_log_level(_), do: :info

  defp session(conn, _opts) do
    cookie_opts =
      Keyword.put(
        @session.cookie_opts,
        :secure,
        Application.get_env(:mdnote, :secure_cookies, false)
      )

    Plug.Session.call(conn, %{@session | cookie_opts: cookie_opts})
  end

  defp security_headers(conn, _opts) do
    conn
    |> Plug.Conn.put_resp_header("content-security-policy", @content_security)
    |> Plug.Conn.put_resp_header("x-content-type-options", "nosniff")
    |> Plug.Conn.put_resp_header("x-frame-options", "DENY")
    |> Plug.Conn.put_resp_header("referrer-policy", "no-referrer")
  end
end
