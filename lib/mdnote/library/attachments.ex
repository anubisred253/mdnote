defmodule MDNote.Library.Attachments do
  @moduledoc false

  alias MDNote.Library.{Attachment, Journal, Note, NoteCipher, NoteGrants, Paths, Server}
  alias MDNote.Repo

  @limit 16 * 1024 * 1024

  def upload(file, context \\ nil)

  def upload(%Plug.Upload{path: path, filename: filename}, context) do
    with {:ok, name} <- Paths.name(filename),
         {:ok, %File.Stat{type: :regular, size: size}} <- File.lstat(path),
         :ok <- check_size(size),
         {:ok, bytes} <- File.read(path),
         :ok <- check_size(byte_size(bytes)) do
      Server.run(:upload_attachment, [name, bytes, context])
    else
      {:ok, _} -> {:error, :invalid_file}
      error -> error
    end
  end

  def upload(_, _), do: {:error, :invalid_file}

  def upload_private(name, bytes, context) do
    with {:ok, name} <- Paths.name(name),
         :ok <- check_size(byte_size(bytes)) do
      Server.run(:upload_attachment, [name, bytes, context])
    end
  end

  def get(id), do: Server.run(:get_attachment, [id, nil])

  def get_asset(filename) do
    case String.split(filename, ".", parts: 2) do
      [id, _ext] -> Server.run(:get_attachment, [id, filename])
      _ -> {:error, :not_found}
    end
  end

  def get_private(filename, access) do
    case String.split(filename, ".", parts: 2) do
      [id, _ext] -> Server.run(:get_attachment, [id, filename, access])
      _ -> {:error, :not_found}
    end
  end

  def store(root, name, bytes, context) do
    with {:ok, owner, key} <- upload_context(context) do
      store_asset(root, name, bytes, owner, key)
    end
  end

  defp upload_context(nil), do: {:ok, nil, nil}

  defp upload_context({id, access}) do
    with {:ok, %Note{key_envelope: envelope} = note} when is_binary(envelope) <-
           MDNote.Library.fetch(Note, id),
         {:ok, key} <- NoteGrants.key(note, access) do
      {:ok, note.id, key}
    else
      _ -> {:error, :note_locked}
    end
  end

  defp store_asset(root, name, bytes, owner, key) do
    {id, attrs} = prepare(name, bytes)
    stored = if key, do: NoteCipher.seal(key, "asset:" <> id, bytes), else: bytes
    stored_name = if key, do: seal_name(name, key, id), else: name

    attrs =
      Map.merge(attrs, %{
        content_hash: Paths.digest(stored),
        private_note_id: owner,
        original_name: stored_name
      })

    operation = Ecto.UUID.generate()
    staged = Paths.stage(operation)
    path = attrs.relative_path
    hash = attrs.content_hash

    with :ok <- Paths.available(root, path),
         :ok <- Paths.write_stage(root, staged, stored),
         :ok <-
           Journal.run(
             root,
             operation,
             Journal.transfer("publish", staged, path, nil, Paths.file_fingerprint(hash)),
             [Journal.mutation("insert", "attachment", id, attrs)]
           ) do
      {:ok,
       %{
         id: id,
         original_name: name,
         relative_path: path,
         mime_type: attrs.mime_type,
         size: byte_size(bytes),
         image: raster?(attrs.mime_type)
       }}
    end
  end

  def prepare(name, bytes) do
    id = Ecto.UUID.generate()
    {mime, extension} = media_type(bytes, name)

    {id,
     %{
       original_name: name,
       relative_path: "attachments/#{id}#{extension}",
       mime_type: mime,
       size: byte_size(bytes),
       content_hash: Paths.digest(bytes)
     }}
  end

  def read(root, id, filename, access \\ nil) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Attachment{} = attachment <- Repo.get(Attachment, uuid),
         true <- is_nil(filename) or filename == Path.basename(attachment.relative_path),
         {:ok, attachment, bytes} <- read_access(root, attachment, access) do
      {:ok, attachment, bytes}
    else
      {:error, _} = error -> error
      _ -> {:error, :not_found}
    end
  end

  def read_stored(root, attachment) do
    allowance = if attachment.private_note_id, do: NoteCipher.overhead(), else: 0

    Paths.read_verified(
      root,
      attachment.relative_path,
      attachment.content_hash,
      @limit + allowance
    )
  end

  defp read_access(root, %{private_note_id: nil} = attachment, nil) do
    with {:ok, bytes} <- read_stored(root, attachment), do: {:ok, attachment, bytes}
  end

  defp read_access(root, %{private_note_id: owner} = attachment, access)
       when is_binary(owner) and not is_nil(access) do
    with %Note{} = note <- Repo.get(Note, owner),
         {:ok, key} <- NoteGrants.key(note, access),
         {:ok, stored} <- read_stored(root, attachment),
         {:ok, bytes} <- NoteCipher.open(key, "asset:" <> attachment.id, stored),
         {:ok, name} <- open_name(attachment, key) do
      {:ok, %{attachment | original_name: name}, bytes}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  defp read_access(_, _, _), do: {:error, :not_found}

  def seal_name(name, key, id),
    do: key |> NoteCipher.seal("asset-name:" <> id, name) |> Base.encode64()

  def open_name(attachment, key) do
    case Base.decode64(attachment.original_name) do
      {:ok, sealed} -> NoteCipher.open(key, "asset-name:" <> attachment.id, sealed)
      :error -> {:error, :external_change}
    end
  end

  def raster?(mime), do: mime in ["image/png", "image/jpeg", "image/gif", "image/webp"]

  defp check_size(0), do: {:error, :invalid_file}
  defp check_size(size) when size <= @limit, do: :ok
  defp check_size(_), do: {:error, :attachment_too_large}

  defp media_type(<<137, "PNG\r\n", 26, "\n", _::binary>>, _), do: {"image/png", ".png"}
  defp media_type(<<255, 216, 255, _::binary>>, _), do: {"image/jpeg", ".jpg"}
  defp media_type(<<"GIF87a", _::binary>>, _), do: {"image/gif", ".gif"}
  defp media_type(<<"GIF89a", _::binary>>, _), do: {"image/gif", ".gif"}

  defp media_type(<<"RIFF", _length::binary-size(4), "WEBP", _::binary>>, _),
    do: {"image/webp", ".webp"}

  defp media_type(_, name) do
    extension = name |> Path.extname() |> String.downcase()

    {"application/octet-stream",
     if(Regex.match?(~r/\A\.[a-z0-9]{1,10}\z/, extension), do: extension, else: ".bin")}
  end
end
