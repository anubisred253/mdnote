defmodule MDNote.Library.Paths do
  @moduledoc false

  @notebooks "notebooks"
  @journal "runtime/journal"
  @max_component_bytes 180
  @reserved ~r/\A(?:con|prn|aux|nul|conin\$|conout\$|com[0-9¹²³]|lpt[0-9¹²³])\z/iu
  @invalid ~r/[<>:"\/\\|?*\p{Cc}]/u

  def notebooks, do: @notebooks
  def trash(id), do: "trash/" <> id
  def stage(id), do: @journal <> "/" <> id <> ".stage"
  def quarantine(id), do: @journal <> "/" <> id <> ".removed"

  def name(value, reserved_suffix_bytes \\ 0)

  def name(value, reserved_suffix_bytes) when is_binary(value) do
    with true <- String.valid?(value),
         normalized = String.normalize(value, :nfc),
         true <- valid_name?(normalized, reserved_suffix_bytes) do
      {:ok, normalized}
    else
      _ -> {:error, :invalid_name}
    end
  end

  def name(_, _), do: {:error, :invalid_name}

  def key(value), do: value |> String.normalize(:nfc) |> String.downcase()

  def layout(root) do
    with :ok <- ensure_directory(Path.expand(root)),
         :ok <- ensure_directory(Path.join(root, @notebooks)),
         :ok <- ensure_directory(Path.join(root, "attachments")),
         :ok <- ensure_directory(Path.join(root, "trash")),
         :ok <- ensure_directory(Path.join(root, @journal)) do
      :ok
    end
  end

  def resolve(root, relative) when is_binary(relative) do
    parts = String.split(relative, "/")

    if Enum.all?(parts, &match?({:ok, _}, name(&1))) do
      {leaf, parent} = List.pop_at(parts, -1)
      absolute_parent = Path.join([Path.expand(root) | parent])

      # layout/1 validates the configured root and all of its parents.
      with :ok <- check_parents(Path.expand(root), parent) do
        {:ok, Path.join(absolute_parent, leaf)}
      end
    else
      {:error, :unsafe_path}
    end
  end

  def available(root, relative) do
    with {:ok, path} <- resolve(root, relative),
         {:ok, entries} <- File.ls(Path.dirname(path)) do
      target = key(Path.basename(path))

      if Enum.any?(entries, &(key(&1) == target)),
        do: {:error, :name_conflict},
        else: :ok
    end
  end

  def fingerprint(root, relative, replacements \\ %{}) do
    with {:ok, path} <- resolve(root, relative), do: fingerprint_path(path, replacements)
  end

  def read_note(root, relative, expected),
    do: read_verified(root, relative, expected, 8 * 1024 * 1024)

  def read_verified(root, relative, expected, limit) do
    with {:ok, path} <- resolve(root, relative),
         {:ok, %File.Stat{type: :regular, size: size}} when size <= limit <-
           File.lstat(path),
         {:ok, body} <- File.read(path),
         true <- digest(body) == expected do
      {:ok, body}
    else
      {:error, :unsafe_path} = error -> error
      {:error, reason} when reason not in [:enoent, :enotdir] -> {:error, reason}
      _ -> {:error, :external_change}
    end
  end

  def digest(bytes), do: Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
  def file_fingerprint(hash), do: "file:" <> hash
  def empty_directory_fingerprint, do: directory_digest([])

  def tree_fingerprint(root, directories, files) do
    children = Enum.group_by(directories ++ Map.keys(files), &Path.dirname/1)
    fingerprint_tree(root, children, files)
  end

  defp fingerprint_tree(path, children, files) do
    entries =
      children
      |> Map.get(path, [])
      |> Enum.map(fn child ->
        {Path.basename(child),
         Map.get_lazy(files, child, fn -> fingerprint_tree(child, children, files) end)}
      end)

    directory_digest(entries)
  end

  defp directory_digest(entries) do
    # The original filesystem fingerprints store child names in descending order.
    ordered = Enum.sort_by(entries, &elem(&1, 0), :desc)
    "directory:" <> digest(:erlang.term_to_binary(ordered))
  end

  def write_stage(root, relative, content) do
    with {:ok, path} <- resolve(root, relative),
         {:ok, file} <- :file.open(path, [:write, :binary, :raw, :exclusive]) do
      result =
        try do
          with :ok <- :file.write(file, content), do: :file.sync(file)
        after
          :file.close(file)
        end

      with :ok <- result, do: sync_parent(path)
    end
  end

  def directory_stage(root, relative) do
    with {:ok, path} <- resolve(root, relative),
         :ok <- File.mkdir(path),
         :ok <- sync_directory(path),
         do: sync_parent(path)
  end

  def rename(root, from, to) do
    with {:ok, source} <- resolve(root, from),
         {:ok, target} <- resolve(root, to),
         :ok <- File.rename(source, target),
         :ok <- sync_parent(target),
         do: sync_parent(source)
  end

  # A hard link publishes a complete new file without allowing kernel-level
  # replacement if another file has appeared at the destination.
  def publish(root, from, to) do
    with {:ok, source} <- resolve(root, from),
         {:ok, target} <- resolve(root, to),
         :ok <- File.ln(source, target),
         do: sync_parent(target)
  end

  def sync_location(root, relative) do
    with {:ok, path} <- resolve(root, relative), do: sync_parent(path)
  end

  def remove_artifact(root, relative, expected) do
    with {:ok, found} <- fingerprint(root, relative),
         {:ok, path} <- resolve(root, relative) do
      cond do
        is_nil(found) ->
          sync_parent(path)

        found != expected ->
          {:error, :unexpected_artifact}

        String.starts_with?(found, "directory:") ->
          with :ok <- File.rmdir(path), do: sync_parent(path)

        true ->
          with :ok <- File.rm(path), do: sync_parent(path)
      end
    end
  end

  defp valid_name?(value, suffix) do
    value != "" and value == String.trim(value) and value not in [".", ".."] and
      byte_size(value) + suffix <= @max_component_bytes and not String.ends_with?(value, ".") and
      not Regex.match?(@invalid, value) and
      not Regex.match?(
        @reserved,
        value |> String.split(".", parts: 2) |> hd() |> String.trim_trailing()
      )
  end

  defp ensure_directory(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :directory}} ->
        if Path.dirname(path) == path, do: :ok, else: ensure_directory(Path.dirname(path))

      {:error, :enoent} ->
        parent = Path.dirname(path)

        with true <- parent != path,
             :ok <- ensure_directory(parent),
             :ok <- mkdir_if_absent(path) do
          sync_directory(parent)
        else
          false -> {:error, :unsafe_path}
          error -> error
        end

      {:ok, _} ->
        {:error, :unsafe_path}

      error ->
        error
    end
  end

  defp mkdir_if_absent(path) do
    case File.mkdir(path) do
      {:error, :eexist} -> check_directory(path)
      result -> result
    end
  end

  defp check_directory(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :directory}} -> :ok
      {:ok, _} -> {:error, :unsafe_path}
      error -> error
    end
  end

  defp check_parents(root, components) do
    Enum.reduce_while(components, {:ok, root}, fn part, {:ok, current} ->
      path = Path.join(current, part)

      case check_directory(path) do
        :ok -> {:cont, {:ok, path}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp fingerprint_path(path, replacements) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular}} -> substituted_fingerprint(path, replacements)
      {:ok, %File.Stat{type: :directory}} -> fingerprint_directory(path, replacements)
      {:ok, _} -> {:error, :unsafe_path}
      {:error, :enoent} -> {:ok, nil}
      error -> error
    end
  end

  defp substituted_fingerprint(path, replacements) do
    with {:ok, current} <- fingerprint_file(path) do
      case Map.fetch(replacements, path) do
        :error -> {:ok, current}
        {:ok, {^current, original}} -> {:ok, original}
        {:ok, _} -> {:error, :unexpected_filesystem_state}
      end
    end
  end

  defp fingerprint_file(path) do
    with {:ok, file} <- :file.open(path, [:read, :binary, :raw]) do
      try do
        hash_chunks(file, :crypto.hash_init(:sha256))
      after
        :file.close(file)
      end
    end
  end

  defp hash_chunks(file, ctx) do
    case :file.read(file, 64 * 1024) do
      {:ok, bytes} -> hash_chunks(file, :crypto.hash_update(ctx, bytes))
      :eof -> {:ok, file_fingerprint(Base.encode16(:crypto.hash_final(ctx), case: :lower))}
      error -> error
    end
  end

  defp fingerprint_directory(path, replacements) do
    with {:ok, names} <- File.ls(path),
         {:ok, entries} <- fingerprint_entries(path, names, replacements) do
      {:ok, directory_digest(entries)}
    end
  end

  defp fingerprint_entries(path, names, replacements) do
    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, entries} ->
      case fingerprint_path(Path.join(path, name), replacements) do
        {:ok, nil} -> {:halt, {:error, :external_change}}
        {:ok, fingerprint} -> {:cont, {:ok, [{name, fingerprint} | entries]}}
        error -> {:halt, error}
      end
    end)
  end

  defp sync_parent(path), do: sync_directory(Path.dirname(path))

  defp sync_directory(path) do
    # Windows does not offer fsync on directory handles through OTP. The
    # staged regular file is still synced there before any replacement.
    if match?({:win32, _}, :os.type()) do
      :ok
    else
      with {:ok, directory} <- :file.open(path, [:read, :raw, :directory]) do
        try do
          :file.sync(directory)
        after
          :file.close(directory)
        end
      end
    end
  end
end
