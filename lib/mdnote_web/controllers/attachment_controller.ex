defmodule MDNoteWeb.AttachmentController do
  use Phoenix.Controller, formats: [:json]

  alias MDNote.Library.Attachments
  alias MDNoteWeb.CoreSession

  @limit 16 * 1024 * 1024

  def create(conn, _params) do
    case Attachments.upload(conn.body_params["file"]) do
      {:ok, attachment} -> conn |> put_status(201) |> json(%{attachment: attachment})
      {:error, :attachment_too_large} -> error(conn, 413, :attachment_too_large)
      {:error, reason} when reason in [:invalid_file, :invalid_name] -> error(conn, 422, reason)
      {:error, reason} -> storage_error(conn, reason)
    end
  end

  def show(conn, %{"id" => id}), do: deliver(conn, Attachments.get(id))
  def asset(conn, %{"filename" => filename}), do: deliver(conn, Attachments.get_asset(filename))

  def private_asset(conn, %{"filename" => filename, "unlock" => token}),
    do: deliver(conn, Attachments.get_private(filename, {get_session(conn, :token), token}))

  def create_private(conn, %{"id" => id}) do
    with {_, _} = access <- CoreSession.note_access(conn),
         [encoded] when byte_size(encoded) <= 600 <- get_req_header(conn, "x-mdnote-filename"),
         {:ok, bytes, conn} <- read_body(conn, length: @limit + 1),
         {:ok, attachment} <- Attachments.upload_private(URI.decode(encoded), bytes, {id, access}) do
      conn |> put_status(201) |> json(%{attachment: attachment})
    else
      {:more, _, conn} -> error(conn, 413, :attachment_too_large)
      {:error, :attachment_too_large} -> error(conn, 413, :attachment_too_large)
      {:error, reason} when reason in [:invalid_file, :invalid_name] -> error(conn, 422, reason)
      {:error, :note_locked} -> error(conn, 423, :note_locked)
      {:error, reason} -> storage_error(conn, reason)
      nil -> error(conn, 423, :note_locked)
      _ -> error(conn, 422, :invalid_file)
    end
  end

  defp deliver(conn, {:ok, attachment, bytes}) do
    disposition = if Attachments.raster?(attachment.mime_type), do: "inline", else: "attachment"
    filename = URI.encode(attachment.original_name, &URI.char_unreserved?/1)

    conn
    |> put_resp_header("content-type", attachment.mime_type)
    |> put_resp_header("content-disposition", disposition <> "; filename*=UTF-8''" <> filename)
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header(
      "content-security-policy",
      "default-src 'none'; frame-ancestors 'none'; sandbox"
    )
    |> send_resp(200, bytes)
  end

  defp deliver(conn, {:error, :not_found}), do: error(conn, 404, :not_found)
  defp deliver(conn, {:error, :note_locked}), do: error(conn, 404, :not_found)
  defp deliver(conn, {:error, :external_change}), do: error(conn, 409, :external_change)
  defp deliver(conn, {:error, :unsafe_path}), do: error(conn, 409, :unsafe_path)
  defp deliver(conn, {:error, reason}), do: storage_error(conn, reason)

  defp storage_error(conn, :recovery_required), do: error(conn, 503, :recovery_required)
  defp storage_error(conn, _reason), do: error(conn, 503, :storage_unavailable)

  defp error(conn, status, code),
    do: conn |> put_status(status) |> json(%{error: Atom.to_string(code)})
end
