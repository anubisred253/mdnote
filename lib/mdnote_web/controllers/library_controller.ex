defmodule MDNoteWeb.LibraryController do
  use Phoenix.Controller, formats: [:json]

  alias MDNote.Library
  alias MDNote.Accounts.LoginThrottle
  alias MDNote.Library.NoteGrants
  alias MDNoteWeb.CoreSession

  def search(conn, params), do: result(conn, Library.search(params), :search)
  def rebuild_search(conn, _params), do: result(conn, Library.rebuild_search(), :search)
  def trash(conn, _params), do: result(conn, Library.list_trash(), :trash)

  def restore_trash(conn, %{"id" => id}),
    do: result(conn, Library.restore_trash(id, conn.body_params), nil)

  def purge_trash(conn, %{"id" => id}), do: result(conn, Library.purge_trash(id), nil)
  def empty_trash(conn, _params), do: result(conn, Library.empty_trash(), nil)

  def import_markdown(conn, _params),
    do: result(conn, Library.import_markdown(conn.body_params), :imported, 201)

  def export_markdown(conn, params) do
    case Library.export_markdown(params, CoreSession.note_access(conn)) do
      {:ok, {name, type, body}} ->
        send_export(conn, name, type, body)

      {:ok, {name, type, body, skipped}} ->
        conn
        |> put_resp_header("x-mdnote-skipped-encrypted", Integer.to_string(skipped))
        |> send_export(name, type, body)

      error ->
        result(conn, error, nil)
    end
  end

  defp send_export(conn, name, type, body) do
    filename = URI.encode(name, &URI.char_unreserved?/1)

    conn
    |> put_resp_content_type(type)
    |> put_resp_header("content-disposition", "attachment; filename*=UTF-8''" <> filename)
    |> send_resp(200, body)
  end

  def enable_encryption(conn, %{"id" => id}),
    do: result(conn, Library.enable_encryption(id, conn.body_params), :note)

  def disable_encryption(conn, %{"id" => id}) do
    check_password(conn, fn ->
      result(conn, Library.disable_encryption(id, conn.body_params), :note)
    end)
  end

  def unlock(conn, %{"id" => id}) do
    check_password(conn, fn ->
      case Library.unlock_note(id, conn.body_params["password"], get_session(conn, :token)) do
        {:ok, unlocked} -> json(conn, unlocked)
        error -> result(conn, error, nil)
      end
    end)
  end

  def close_unlock(conn, _params) do
    if {session, token} = CoreSession.note_access(conn), do: NoteGrants.close(session, token)
    send_resp(conn, 204, "")
  end

  defp check_password(conn, action) do
    case LoginThrottle.take(conn.remote_ip, :note_unlock_throttle) do
      :ok ->
        response = action.()

        if response.status in 200..299,
          do: LoginThrottle.refund(conn.remote_ip, :note_unlock_throttle)

        response

      {:error, {:rate_limited, seconds}} ->
        conn
        |> put_resp_header("retry-after", Integer.to_string(seconds))
        |> put_status(429)
        |> json(%{error: "note_unlock_rate_limited"})
    end
  end

  def favorite(conn, %{"id" => id}),
    do: result(conn, Library.favorite(id, conn.body_params["favorite"]), :note)

  def notebooks(conn, _params), do: result(conn, Library.list_notebooks(), :notebooks)

  def create_notebook(conn, _params),
    do: result(conn, Library.create_notebook(conn.body_params), :notebook, 201)

  def update_notebook(conn, %{"id" => id}),
    do: result(conn, Library.update_notebook(id, conn.body_params), :notebook)

  def delete_notebook(conn, %{"id" => id} = params),
    do: result(conn, Library.delete_notebook(id, params["recursive"] == "true"), nil)

  def notes(conn, params), do: result(conn, Library.list_notes(params), :notes)

  def create_note(conn, _params),
    do: result(conn, Library.create_note(conn.body_params), :note, 201)

  def note(conn, %{"id" => id}), do: result(conn, Library.get_note(id), :note)

  def save_note(conn, %{"id" => id}),
    do:
      result(conn, Library.save_note(id, conn.body_params, CoreSession.note_access(conn)), :note)

  def update_note(conn, %{"id" => id}),
    do: result(conn, Library.update_note(id, conn.body_params), :note)

  def copy_note(conn, %{"id" => id}),
    do: result(conn, Library.copy_note(id, conn.body_params), :note, 201)

  def delete_note(conn, %{"id" => id}), do: result(conn, Library.delete_note(id), nil)

  defp result(conn, response, key, status \\ 200)
  defp result(conn, :ok, nil, _status), do: send_resp(conn, 204, "")

  defp result(conn, {:ok, value}, key, status),
    do: conn |> put_status(status) |> json(%{key => value})

  defp result(conn, {:error, {:revision_conflict, revision}}, _key, _status) do
    conn |> put_status(409) |> json(%{error: "revision_conflict", current_revision: revision})
  end

  defp result(conn, {:error, reason}, _key, _status) do
    {status, code} = error_status(reason)
    conn |> put_status(status) |> json(%{error: code})
  end

  defp error_status(:not_found), do: {404, "not_found"}
  defp error_status(:content_too_large), do: {413, "content_too_large"}
  defp error_status(:recovery_required), do: {503, "recovery_required"}
  defp error_status(:search_index_unavailable), do: {503, "search_index_unavailable"}
  defp error_status(:transfer_too_large), do: {413, "transfer_too_large"}
  defp error_status(:note_locked), do: {423, "note_locked"}
  defp error_status(:too_many_unlocks), do: {429, "too_many_unlocks"}

  defp error_status(reason)
       when reason in [
              :invalid_sort,
              :invalid_search,
              :invalid_view,
              :invalid_name,
              :invalid_content,
              :unparsed_attachment_markup,
              :invalid_revision,
              :invalid_favorite,
              :invalid_note_password,
              :wrong_note_password,
              :password_mismatch,
              :invalid_import,
              :import_needs_markdown,
              :invalid_import_encoding,
              :invalid_import_path
            ],
       do: {422, Atom.to_string(reason)}

  defp error_status(reason)
       when reason in [
              :name_conflict,
              :external_change,
              :unsafe_path,
              :notebook_not_empty,
              :notebook_cycle,
              :restore_destination_required,
              :missing_export_attachment,
              :note_not_encrypted,
              :note_already_encrypted,
              :encrypted_copy,
              :private_attachment
            ],
       do: {409, Atom.to_string(reason)}

  defp error_status(reason) when reason in [:enoent, :enotdir], do: {409, "external_change"}
  defp error_status(_reason), do: {503, "storage_unavailable"}
end
