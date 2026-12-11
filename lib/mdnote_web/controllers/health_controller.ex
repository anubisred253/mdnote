defmodule MDNoteWeb.HealthController do
  use Phoenix.Controller, formats: [:json]

  def show(conn, _params) do
    case MDNote.Repo.query("SELECT 1 FROM users LIMIT 1", [], timeout: 2_000) do
      {:ok, _} -> json(conn, %{status: "ok"})
      {:error, _} -> unavailable(conn)
    end
  rescue
    DBConnection.ConnectionError -> unavailable(conn)
  end

  defp unavailable(conn),
    do: conn |> put_status(:service_unavailable) |> json(%{status: "unavailable"})
end
