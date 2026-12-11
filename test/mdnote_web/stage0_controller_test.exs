defmodule MDNoteWeb.Stage0ControllerTest do
  use ExUnit.Case

  import Phoenix.ConnTest
  import Plug.Conn, only: [get_resp_header: 2]

  @endpoint MDNoteWeb.Endpoint

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(MDNote.Repo)
    MDNote.Stage0.seed!()
    :ok
  end

  test "health and fixture endpoints respond to HTTP requests" do
    assert %{"status" => "ok"} = build_conn() |> get("/healthz") |> json_response(200)

    assert %{"markdown" => markdown} =
             build_conn() |> get("/api/stage0/fixtures/roundtrip") |> json_response(200)

    assert markdown =~ "中文 Markdown 往返"
    assert markdown =~ "../../attachments/stage0/sample.png"
    assert 404 == build_conn() |> get("/api/stage0/fixtures/missing") |> Map.fetch!(:status)
  end

  test "search returns seeded matches and rejects invalid parameters" do
    assert %{"results" => [%{"id" => "search"}]} =
             build_conn() |> get("/api/stage0/search", q: "NAS内网") |> json_response(200)

    assert %{"error" => _} =
             build_conn()
             |> get("/api/stage0/search", q: String.duplicate("汉", 86))
             |> json_response(400)

    assert %{"error" => _} =
             build_conn() |> get("/api/stage0/search", q: %{nested: "研发"}) |> json_response(400)
  end

  test "serves only the known attachment fixture names" do
    response = get(build_conn(), "/stage0/library/attachments/stage0/sample.png")
    assert <<137, "PNG", _::binary>> = response(response, 200)
    assert ["image/png" <> _] = get_resp_header(response, "content-type")

    assert 404 ==
             build_conn()
             |> get("/stage0/library/attachments/stage0/other.png")
             |> Map.fetch!(:status)
  end
end
