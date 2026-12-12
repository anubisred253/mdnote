defmodule MDNoteWeb.SessionController do
  use Phoenix.Controller, formats: [:json]

  alias MDNote.Accounts
  alias MDNote.Accounts.LoginThrottle
  alias MDNote.Library.NoteGrants
  alias Plug.CSRFProtection

  def show(conn, _params) do
    user = Accounts.current_user(get_session(conn, :token))
    json(conn, session_data(user))
  end

  def create(conn, _params) do
    body = conn.body_params

    with :ok <- LoginThrottle.take(conn.remote_ip),
         {:ok, user} <- Accounts.authenticate(body["username"], body["password"]),
         {:ok, token} <- Accounts.new_session(user, get_session(conn, :token)) do
      renew_session(conn, user, token)
    else
      {:error, :invalid_credentials} ->
        conn |> put_status(:unauthorized) |> json(%{error: "invalid_credentials"})

      {:error, {:rate_limited, seconds}} ->
        limited(conn, seconds)
    end
  end

  def change_password(conn, _params) do
    user = conn.assigns.current_user
    body = conn.body_params
    throttle = :password_change_throttle

    with :ok <- LoginThrottle.take(conn.remote_ip, throttle),
         {:ok, token} <-
           Accounts.change_password(
             user,
             get_session(conn, :token),
             body["current_password"],
             body["new_password"],
             body["confirmation"]
           ) do
      LoginThrottle.refund(conn.remote_ip, throttle)
      NoteGrants.revoke_all()
      renew_session(conn, user, token)
    else
      {:error, {:rate_limited, seconds}} ->
        limited(conn, seconds)

      {:error, :authentication_required} ->
        conn |> put_status(:unauthorized) |> json(%{error: "authentication_required"})

      {:error, reason}
      when reason in [:wrong_current_password, :invalid_password, :password_mismatch] ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: Atom.to_string(reason)})
    end
  end

  def delete(conn, _params) do
    NoteGrants.revoke_session(get_session(conn, :token))
    :ok = Accounts.revoke_session(get_session(conn, :token))
    CSRFProtection.delete_csrf_token()
    conn |> clear_session() |> configure_session(drop: true) |> send_resp(204, "")
  end

  defp renew_session(conn, user, token) do
    CSRFProtection.delete_csrf_token()

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(:token, token)
    |> json(session_data(user))
  end

  defp session_data(user) do
    %{
      user: public_user(user),
      csrf_token: CSRFProtection.get_csrf_token(),
      version: :mdnote |> Application.spec(:vsn) |> to_string()
    }
  end

  defp limited(conn, seconds) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> put_status(:too_many_requests)
    |> json(%{error: "rate_limited"})
  end

  defp public_user(nil), do: nil
  defp public_user(user), do: %{id: user.id, username: user.username}
end
