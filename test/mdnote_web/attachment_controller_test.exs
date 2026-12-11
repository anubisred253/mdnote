defmodule MDNoteWeb.AttachmentControllerTest do
  use ExUnit.Case

  import Phoenix.ConnTest
  import Plug.Conn

  alias MDNote.{Accounts, LibraryFixture}

  @endpoint MDNoteWeb.Endpoint
  @moduletag :tmp_dir
  setup context do
    LibraryFixture.checkout(context)
    {:ok, _} = Accounts.create_user("附件测试", "phase-three-test")
    :ok
  end

  test "multipart requires a session, validates content rather than a claimed MIME and sends active content as a download" do
    initial = get(build_conn(), "/api/session")
    %{"user" => nil, "csrf_token" => first_token} = json_response(initial, 200)

    assert upload(initial, first_token, "test.html", "<script>test</script>").status == 401

    logged_in =
      initial
      |> recycle()
      |> put_req_header("x-csrf-token", first_token)
      |> put_req_header("content-type", "application/json")
      |> dispatch(
        @endpoint,
        :post,
        "/api/session",
        Jason.encode!(%{username: "附件测试", password: "phase-three-test"})
      )

    %{"csrf_token" => token} = json_response(logged_in, 200)

    document = "<svg xmlns=\"http://www.w3.org/2000/svg\"><script>ignored</script></svg>"
    assert_error_sent 403, fn -> upload(logged_in, "invalid", "图.svg", document) end

    %{"attachment" => attachment} =
      upload(logged_in, token, "图.svg", document) |> json_response(201)

    refute attachment["image"]
    assert attachment["mime_type"] == "application/octet-stream"
    asset = "/library/" <> attachment["relative_path"]
    assert response(get(build_conn(), asset), 401)
    assert response(get(build_conn(), "/api/attachments/" <> attachment["id"]), 401)

    download = get(recycle(logged_in), asset)
    assert response(download, 200) == document
    assert ["application/octet-stream"] = get_resp_header(download, "content-type")

    assert ["attachment; filename*=UTF-8''%E5%9B%BE.svg"] =
             get_resp_header(download, "content-disposition")

    assert ["nosniff"] = get_resp_header(download, "x-content-type-options")

    image = File.read!(Application.app_dir(:mdnote, "priv/stage0/sample.png"))

    %{"attachment" => %{"image" => true, "id" => image_id}} =
      upload(logged_in, token, "photo.dat", image) |> json_response(201)

    preview = get(recycle(logged_in), "/api/attachments/" <> image_id)
    assert response(preview, 200) == image
    assert ["image/png"] = get_resp_header(preview, "content-type")
    assert ["inline;" <> _] = get_resp_header(preview, "content-disposition")
  end

  defp upload(conn, token, name, bytes) do
    boundary = "mdnote-stage3-test"

    payload =
      "--#{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"#{name}\"\r\n" <>
        "Content-Type: image/png\r\n\r\n" <> bytes <> "\r\n--#{boundary}--\r\n"

    conn
    |> recycle()
    |> put_private(:plug_skip_csrf_protection, false)
    |> put_req_header("x-csrf-token", token)
    |> put_req_header("content-type", "multipart/form-data; boundary=#{boundary}")
    |> dispatch(@endpoint, :post, "/api/attachments", payload)
  end
end
