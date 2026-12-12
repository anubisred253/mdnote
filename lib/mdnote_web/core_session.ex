defmodule MDNoteWeb.CoreSession do
  @moduledoc false

  import Plug.Conn
  alias MDNote.Accounts

  def init(action), do: action

  def note_access(conn) do
    case get_req_header(conn, "x-mdnote-unlock") do
      [token] when byte_size(token) == 43 -> {get_session(conn, :token), token}
      _ -> nil
    end
  end

  def call(conn, :no_cache), do: put_resp_header(conn, "cache-control", "no-store")

  def call(conn, :require_user) do
    case Accounts.current_user(get_session(conn, :token)) do
      nil ->
        conn
        |> put_status(:unauthorized)
        |> Phoenix.Controller.json(%{error: "authentication_required"})
        |> halt()

      user ->
        assign(conn, :current_user, user)
    end
  end
end
