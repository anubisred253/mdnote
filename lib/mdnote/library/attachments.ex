defmodule MDNote.Library.Attachments do
  @moduledoc false

  alias MDNote.Library.{Attachment, Journal, Paths, Server}
  alias MDNote.Repo

  @limit 16 * 1024 * 1024

  def upload(%Plug.Upload{path: path, filename: filename}) do
    with {:ok, name} <- Paths.name(filename),
         {:ok, %File.Stat{type: :regular, size: size}} <- File.lstat(path),
         :ok <- check_size(size),
         {:ok, bytes} <- File.read(path),
         :ok <- check_size(byte_size(bytes)) do
      Server.run(:upload_attachment, [name, bytes])
    else
      {:ok, _} -> {:error, :invalid_file}
      error -> error
    end
  end

  def upload(_), do: {:error, :invalid_file}

  def get(id), do: Server.run(:get_attachment, [id, nil])

  def get_asset(filename) do
    case String.split(filename, ".", parts: 2) do
      [id, _ext] -> Server.run(:get_attachment, [id, filename])
      _ -> {:error, :not_found}
    end
  end

  def store(root, name, bytes) do
    {id, attrs} = prepare(name, bytes)
    operation = Ecto.UUID.generate()
    staged = Paths.stage(operation)
    path = attrs.relative_path
    hash = attrs.content_hash

    with :ok <- Paths.available(root, path),
         :ok <- Paths.write_stage(root, staged, bytes),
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

  def read(root, id, filename) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Attachment{} = attachment <- Repo.get(Attachment, uuid),
         true <- is_nil(filename) or filename == Path.basename(attachment.relative_path),
         {:ok, bytes} <-
           Paths.read_verified(root, attachment.relative_path, attachment.content_hash, @limit) do
      {:ok, attachment, bytes}
    else
      {:error, _} = error -> error
      _ -> {:error, :not_found}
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
