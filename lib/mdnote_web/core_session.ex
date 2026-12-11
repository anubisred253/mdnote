defmodule MDNoteWeb.CoreSession do
  @moduledoc false

  import Plug.Conn
  alias MDNote.Accounts

  def init(action), do: action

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
