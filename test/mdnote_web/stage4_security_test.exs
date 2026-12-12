defmodule MDNoteWeb.Stage4SecurityTest do
  use ExUnit.Case

  import Phoenix.ConnTest
  import Plug.Conn

  alias MDNote.{Accounts, Library, LibraryFixture}

  @endpoint MDNoteWeb.Endpoint
  @moduletag :tmp_dir
  setup context do
    %{root: root} = LibraryFixture.checkout(context)
    assert {:ok, _} = Accounts.create_user("security-test", "isolated-test-password")
    id = rem(System.unique_integer([:positive]), 240) + 1
    %{root: root, client: %{build_conn() | remote_ip: {192, 0, 3, id}}}
  end

  test "requires authentication for search and session-bound CSRF for rebuilding", %{
    client: client
  } do
    assert json_response(get(client, "/api/search?q=private"), 401)["error"] ==
             "authentication_required"

    assert json_response(post(client, "/api/search/rebuild"), 401)["error"] ==
             "authentication_required"

    {session, token} = sign_in(client)

    assert_error_sent 403, fn ->
      json_call(session, :post, "/api/search/rebuild", %{}, nil)
    end

    assert %{"search" => %{"indexed" => 0, "skipped" => 0}} =
             session |> json_call(:post, "/api/search/rebuild", %{}, token) |> json_response(200)

    assert %{"error" => "invalid_search"} =
             session |> recycle() |> get("/api/search?q[]=text") |> json_response(422)

    assert %{"error" => "invalid_search"} =
             session |> recycle() |> get("/api/search?q=text&offset=-2") |> json_response(422)
  end

  test "protects the page from embedding, inline script and cross-origin form submission", %{
    client: client
  } do
    response = get(client, "/login")
    assert [policy] = get_resp_header(response, "content-security-policy")

    for directive <- [
          "script-src 'self'",
          "object-src 'none'",
          "frame-src 'none'",
          "frame-ancestors 'none'",
          "form-action 'self'",
          "base-uri 'self'"
        ] do
      assert policy =~ directive
    end

    assert ["DENY"] = get_resp_header(response, "x-frame-options")
    assert ["nosniff"] = get_resp_header(response, "x-content-type-options")
    assert ["no-referrer"] = get_resp_header(response, "referrer-policy")
  end

  test "protects Markdown transfers and trash operations with the existing session and CSRF checks",
       %{client: client} do
    for path <- ["/api/trash", "/api/export", "/api/export?notebook_id=invalid"] do
      assert %{"error" => "authentication_required"} = client |> get(path) |> json_response(401)
    end

    assert %{"error" => "authentication_required"} =
             client |> post("/api/import") |> json_response(401)

    assert %{"error" => "authentication_required"} =
             client |> delete("/api/trash") |> json_response(401)

    {session, token} = sign_in(client)
    id = Ecto.UUID.generate()

    for {verb, path} <- [
          {:post, "/api/import"},
          {:post, "/api/trash/#{id}/restore"},
          {:delete, "/api/trash"},
          {:delete, "/api/trash/#{id}"},
          {:put, "/api/notes/#{id}/favorite"}
        ] do
      assert_error_sent 403, fn -> json_call(session, verb, path, %{}, nil) end
    end

    assert %{"error" => "invalid_favorite"} =
             session
             |> json_call(:put, "/api/notes/#{id}/favorite", %{"favorite" => "yes"}, token)
             |> json_response(422)
  end

  test "rejects invalid resource paths, invalid JSON shape and entity names containing separators",
       %{client: client} do
    {session, token} = sign_in(client)

    assert %{"error" => "invalid_name"} =
             session
             |> json_call(:post, "/api/notebooks", %{"name" => "../outside"}, token)
             |> json_response(422)

    assert %{"error" => "invalid_name"} =
             session |> json_call(:post, "/api/notebooks", [], token) |> json_response(422)

    assert %{"error" => "not_found"} =
             session |> recycle() |> get("/api/notes/not-a-resource-id") |> json_response(404)

    assert %{"error" => "not_found"} =
             session
             |> recycle()
             |> get("/library/attachments/not-an-attachment.txt")
             |> json_response(404)

    assert {:ok, []} = Library.list_notebooks()
  end

  test "enforces the file size limit before adding an attachment", %{root: root} do
    path = Path.join(root, "oversize.txt")

    File.open!(path, [:write, :binary], fn file ->
      {:ok, _} = :file.position(file, 16 * 1024 * 1024)
      :ok = IO.binwrite(file, "x")
    end)

    upload = %Plug.Upload{path: path, filename: "oversize.txt", content_type: "text/plain"}
    assert {:error, :attachment_too_large} = MDNote.Library.Attachments.upload(upload)
    assert MDNote.Repo.aggregate(MDNote.Library.Attachment, :count) == 0
  end

  test "refuses a notebook directory redirected through a filesystem link", %{root: root} do
    assert {:ok, book} = Library.create_notebook(%{"name" => "书库"})
    redirect = Path.join(root, book.relative_path)
    outside = Path.join(root, "outside-notebooks")
    File.mkdir!(outside)
    File.write!(Path.join(outside, "keep.md"), "原文件")
    File.rmdir!(redirect)

    if match?({:win32, _}, :os.type()) do
      {_, 0} =
        System.cmd(
          "powershell.exe",
          [
            "-NoProfile",
            "-NonInteractive",
            "-Command",
            "New-Item -ItemType Junction -Path $env:MDNOTE_TEST_LINK -Target $env:MDNOTE_TEST_TARGET -ErrorAction Stop | Out-Null"
          ],
          env: [{"MDNOTE_TEST_LINK", redirect}, {"MDNOTE_TEST_TARGET", outside}],
          stderr_to_stdout: true
        )
    else
      File.ln_s!(outside, redirect)
    end

    try do
      assert {:error, :unsafe_path} =
               Library.create_note(%{
                 "notebook_id" => book.id,
                 "title" => "keep",
                 "content" => "覆盖"
               })

      assert File.read!(Path.join(outside, "keep.md")) == "原文件"
      assert File.ls!(outside) == ["keep.md"]
    after
      if File.rm(redirect) != :ok, do: File.rmdir(redirect)
    end
  end

  defp sign_in(client) do
    bootstrap = get(client, "/api/session")
    %{"csrf_token" => token} = json_response(bootstrap, 200)

    session =
      json_call(
        bootstrap,
        :post,
        "/api/session",
        %{"username" => "security-test", "password" => "isolated-test-password"},
        token
      )

    %{"csrf_token" => active_token} = json_response(session, 200)
    {session, active_token}
  end

  defp json_call(previous, method, path, data, token) do
    conn =
      %{recycle(previous) | remote_ip: previous.remote_ip}
      |> put_private(:plug_skip_csrf_protection, false)
      |> put_req_header("content-type", "application/json")

    conn = if token, do: put_req_header(conn, "x-csrf-token", token), else: conn
    dispatch(conn, @endpoint, method, path, Jason.encode!(data))
  end
end
