defmodule MDNoteWeb.Stage0Controller do
  use Phoenix.Controller, formats: [:html, :json]

  alias MDNote.Stage0

  def fixtures(conn, _params), do: json(conn, %{fixtures: Stage0.fixtures()})

  def fixture(conn, %{"id" => id}) do
    case Stage0.fixture(id) do
      nil -> send_resp(conn, 404, "Fixture not found")
      fixture -> json(conn, fixture)
    end
  end

  def search(conn, %{"q" => query}) when is_binary(query) and byte_size(query) <= 256 do
    json(conn, %{results: Stage0.search(query)})
  end

  def search(conn, _params) do
    conn
    |> put_status(:bad_request)
    |> json(%{error: "Expected a query of at most 256 bytes"})
  end

  def attachment(conn, %{"name" => "sample.png"}) do
    conn
    |> put_resp_content_type("image/png")
    |> send_file(200, Application.app_dir(:mdnote, "priv/stage0/sample.png"))
  end

  def attachment(conn, %{"name" => "sample.txt"}) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_file(200, Application.app_dir(:mdnote, "priv/stage0/sample.txt"))
  end

  def attachment(conn, _params), do: send_resp(conn, 404, "Fixture attachment not found")

  def note_page(conn, %{"path" => _path}) do
    if Enum.any?(Stage0.fixtures(), &(&1.path == conn.request_path)) do
      index(conn, %{})
    else
      send_resp(conn, 404, "Fixture not found")
    end
  end

  def index(conn, _params) do
    path = Application.app_dir(:mdnote, "priv/static/index.html")

    if File.regular?(path) do
      conn |> put_resp_content_type("text/html") |> send_file(200, path)
    else
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(503, "Run npm run build in frontend.")
    end
  end
end
