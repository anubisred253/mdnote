defmodule MDNoteWeb.CoreAPITest do
  use ExUnit.Case

  import Phoenix.ConnTest
  import Plug.Conn

  alias MDNote.{Accounts, LibraryFixture, Repo}
  alias MDNote.Accounts.{Password, User}

  @endpoint MDNoteWeb.Endpoint
  @moduletag :tmp_dir
  @username "用户"
  @password "phase-one-password"

  setup context do
    root = LibraryFixture.checkout(context).root
    assert {:ok, _} = Accounts.create_user(@username, @password)
    client_id = rem(System.unique_integer([:positive]), 240) + 1
    client = %{build_conn() | remote_ip: {192, 0, 2, client_id}}
    %{client: client, root: root}
  end

  test "bootstraps a single hashed account and blocks anonymous library requests", %{
    client: client
  } do
    assert {:error, :account_exists} = Accounts.create_user("another", "another-password")
    assert [%User{password_hash: stored}] = Repo.all(User)
    assert stored =~ "pbkdf2-sha256:600000:"
    assert Password.verify(@password, stored)
    refute stored =~ @password
    refute stored == Password.hash(@password)

    assert %{"error" => "authentication_required"} =
             client |> get("/api/notebooks") |> json_response(401)

    assert %{"error" => "authentication_required"} =
             request(client, :post, "/api/notes", %{"title" => "未授权"}) |> json_response(401)
  end

  test "requires CSRF, rotates the token, revokes the cookie on logout and rejects replay",
       %{client: client} do
    initial = get(client, "/api/session")
    assert %{"user" => nil, "csrf_token" => initial_token} = json_response(initial, 200)
    assert ["no-store"] = get_resp_header(initial, "cache-control")

    assert_error_sent 403, fn ->
      request(initial, :post, "/api/session", credentials())
    end

    logged_in = request(initial, :post, "/api/session", credentials(), initial_token)

    assert %{"user" => %{"username" => @username}, "csrf_token" => token} =
             json_response(logged_in, 200)

    assert token != initial_token
    assert [set_cookie] = get_resp_header(logged_in, "set-cookie")
    assert set_cookie =~ "HttpOnly"
    assert set_cookie =~ "SameSite=Lax"

    assert %{"user" => %{"username" => @username}} =
             logged_in |> recycle() |> get("/api/session") |> json_response(200)

    assert_error_sent 403, fn ->
      request(logged_in, :post, "/api/notebooks", %{"name" => "无法写入"}, initial_token)
    end

    logged_out = request(logged_in, :delete, "/api/session", nil, token)
    assert response(logged_out, 204) == ""

    assert %{"error" => "authentication_required"} =
             logged_out |> recycle() |> get("/api/notes") |> json_response(401)

    assert %{"error" => "authentication_required"} =
             logged_in |> recycle() |> get("/api/notes") |> json_response(401)
  end

  test "reports bad credentials and rate limits login attempts", %{client: client} do
    initial = get(client, "/api/session")
    %{"csrf_token" => token} = json_response(initial, 200)

    for _ <- 1..5 do
      response =
        request(
          initial,
          :post,
          "/api/session",
          %{"username" => "未知", "password" => "wrong"},
          token
        )

      assert %{"error" => "invalid_credentials"} = json_response(response, 401)
    end

    limited = request(initial, :post, "/api/session", credentials(), token)
    assert %{"error" => "rate_limited"} = json_response(limited, 429)
    assert [retry] = get_resp_header(limited, "retry-after")
    assert String.to_integer(retry) in 1..60
  end

  test "changes the login password after verifying it and rotates the active session",
       %{client: client} do
    {session, token} = authenticated(client)
    {other, _} = authenticated(client)
    url = "/api/session/password"
    new = "fresh account passphrase"
    body = %{"current_password" => @password, "new_password" => new, "confirmation" => new}

    assert request(client, :put, url, body) |> json_response(401)
    assert_error_sent 403, fn -> request(session, :put, url, body) end

    assert %{"error" => "wrong_current_password"} =
             request(session, :put, url, %{body | "current_password" => "wrong"}, token)
             |> json_response(422)

    assert %{"error" => "password_mismatch"} =
             request(session, :put, url, %{body | "confirmation" => "different"}, token)
             |> json_response(422)

    updated = request(session, :put, url, body, token)

    assert %{"csrf_token" => rotated, "user" => %{"username" => @username}} =
             json_response(updated, 200)

    assert token != rotated
    assert session |> recycle() |> get("/api/notebooks") |> json_response(401)
    assert other |> recycle() |> get("/api/notebooks") |> json_response(401)

    assert %{"notebooks" => []} =
             updated |> recycle() |> get("/api/notebooks") |> json_response(200)

    assert {:error, :invalid_credentials} = Accounts.authenticate(@username, @password)
    assert {:ok, %User{password_hash: hash}} = Accounts.authenticate(@username, new)
    assert Password.verify(new, hash)

    assert %{"notebook" => %{"name" => "密码变更后创建"}} =
             request(updated, :post, "/api/notebooks", %{"name" => "密码变更后创建"}, rotated)
             |> json_response(201)
  end

  test "creates and edits real Markdown through authenticated HTTP routes", %{
    client: client,
    root: root
  } do
    {session, token} = authenticated(client)

    %{"notebook" => %{"id" => book_id}} =
      request(session, :post, "/api/notebooks", %{"name" => "主目录"}, token) |> json_response(201)

    %{"note" => note} =
      request(session, :post, "/api/notes", %{"title" => "初始", "notebook_id" => book_id}, token)
      |> json_response(201)

    note_url = "/api/notes/#{note["id"]}"
    assert note["revision"] == 1

    assert %{"note" => %{"revision" => 2}} =
             request(
               session,
               :put,
               note_url <> "/content",
               %{"content" => "# 中文\n", "base_revision" => 1},
               token
             )
             |> json_response(200)

    assert %{"error" => "revision_conflict", "current_revision" => 2} =
             request(
               session,
               :put,
               note_url <> "/content",
               %{"content" => "覆盖", "base_revision" => 1},
               token
             )
             |> json_response(409)

    assert %{"error" => "invalid_revision"} =
             request(session, :put, note_url <> "/content", %{"content" => "缺修订"}, token)
             |> json_response(422)

    assert %{"note" => %{"content" => "# 中文\n"}} =
             session |> recycle() |> get(note_url) |> json_response(200)

    assert File.read!(Path.join(root, note["relative_path"])) == "# 中文\n"

    assert %{"notes" => [%{"title" => "初始"}]} =
             session
             |> recycle()
             |> get("/api/notes", %{"notebook_id" => book_id})
             |> json_response(200)

    assert %{"note" => %{"title" => "改名"}} =
             request(session, :patch, note_url, %{"title" => "改名"}, token) |> json_response(200)

    assert %{"note" => %{"id" => copy_id}} =
             request(session, :post, note_url <> "/copy", %{}, token) |> json_response(201)

    assert copy_id != note["id"]

    assert %{"error" => "notebook_not_empty"} =
             request(session, :delete, "/api/notebooks/#{book_id}", nil, token)
             |> json_response(409)

    assert request(session, :delete, note_url, nil, token) |> response(204) == ""
    assert request(session, :delete, "/api/notes/#{copy_id}", nil, token) |> response(204) == ""

    assert request(session, :delete, "/api/notebooks/#{book_id}", nil, token) |> response(204) ==
             ""
  end

  defp credentials, do: %{"username" => @username, "password" => @password}

  defp authenticated(client) do
    anonymous = get(client, "/api/session")
    %{"csrf_token" => first_token} = json_response(anonymous, 200)
    authed = request(anonymous, :post, "/api/session", credentials(), first_token)
    %{"csrf_token" => token} = json_response(authed, 200)
    {authed, token}
  end

  defp request(previous, method, path, body, token \\ nil) do
    conn =
      %{recycle(previous) | remote_ip: previous.remote_ip}
      |> put_private(:plug_skip_csrf_protection, false)

    conn = if token, do: put_req_header(conn, "x-csrf-token", token), else: conn

    if body do
      conn
      |> put_req_header("content-type", "application/json")
      |> dispatch(@endpoint, method, path, Jason.encode!(body))
    else
      dispatch(conn, @endpoint, method, path)
    end
  end
end
