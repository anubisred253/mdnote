defmodule MDNoteWeb.SessionController do
  use Phoenix.Controller, formats: [:json]

  alias MDNote.Accounts
  alias MDNote.Accounts.LoginThrottle
  alias Plug.CSRFProtection

  def show(conn, _params) do
    user = Accounts.current_user(get_session(conn, :token))
    json(conn, %{user: public_user(user), csrf_token: CSRFProtection.get_csrf_token()})
  end

  def create(conn, _params) do
    body = conn.body_params

    with :ok <- LoginThrottle.take(conn.remote_ip),
         {:ok, user} <- Accounts.authenticate(body["username"], body["password"]),
         {:ok, token} <- Accounts.new_session(user, get_session(conn, :token)) do
      CSRFProtection.delete_csrf_token()

      conn
      |> configure_session(renew: true)
      |> clear_session()
      |> put_session(:token, token)
      |> json(%{user: public_user(user), csrf_token: CSRFProtection.get_csrf_token()})
    else
      {:error, :invalid_credentials} ->
        conn |> put_status(:unauthorized) |> json(%{error: "invalid_credentials"})

      {:error, {:rate_limited, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> put_status(:too_many_requests)
        |> json(%{error: "rate_limited"})
    end
  end

  def delete(conn, _params) do
    :ok = Accounts.revoke_session(get_session(conn, :token))
    CSRFProtection.delete_csrf_token()
    conn |> clear_session() |> configure_session(drop: true) |> send_resp(204, "")
  end

  defp public_user(nil), do: nil
  defp public_user(user), do: %{id: user.id, username: user.username}
end
