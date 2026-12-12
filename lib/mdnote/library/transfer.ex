defmodule MDNote.Library.Transfer do
  @moduledoc false
  import Ecto.Query
  alias MDNote.Library

  alias MDNote.Library.{
    AttachmentLinks,
    Attachments,
    Journal,
    Note,
    Notebook,
    Paths,
    ProtectedNotes
  }

  alias MDNote.Repo

  @file_count 240
  @markdown_bytes 8 * 1024 * 1024
  @asset_bytes 16 * 1024 * 1024
  @import_bytes 64 * 1024 * 1024
  @export_bytes 128 * 1024 * 1024
  @export_count 2_000

  def import_markdown(root, params) do
    with {:ok, name} <- Paths.name(params["name"]),
         {:ok, parent} <- import_parent(params["parent_id"]),
         target = Path.join(if(parent, do: parent.relative_path, else: Paths.notebooks()), name),
         :ok <- Library.available(root, target),
         {:ok, documents, assets, folders} <- uploaded_files(params),
         books = plan_books(target, name, parent, folders),
         asset_map = plan_assets(assets),
         {:ok, notes} <- plan_notes(documents, books, asset_map),
         :ok <- commit_import(root, target, books, notes, asset_map) do
      {:ok, %{notebook_id: books[""].id, notes: length(notes), attachments: map_size(asset_map)}}
    end
  end

  defp import_parent(id) when id in [nil, ""], do: {:ok, nil}
  defp import_parent(id), do: Library.fetch(Notebook, id)

  defp uploaded_files(%{"paths" => paths, "files" => files})
       when is_binary(paths) and is_list(files) do
    with true <- length(files) in 1..@file_count,
         {:ok, paths} when is_list(paths) <- Jason.decode(paths),
         true <- length(paths) == length(files),
         {:ok, entries, _size} <- read_uploads(Enum.zip(paths, files)) do
      {documents, assets} = Enum.split_with(entries, & &1.markdown)
      folders = documents |> Enum.flat_map(&ancestors(&1.path)) |> Enum.uniq() |> Enum.sort()
      originals = Enum.map(entries, & &1.path)
      targets = Enum.map(documents, &markdown_path(&1.path))

      cond do
        documents == [] ->
          {:error, :import_needs_markdown}

        duplicate_paths?(originals) or duplicate_paths?(targets ++ folders) ->
          {:error, :name_conflict}

        true ->
          {:ok, documents, assets, folders}
      end
    else
      {:error, reason} when is_atom(reason) -> {:error, reason}
      _ -> {:error, :invalid_import}
    end
  end

  defp uploaded_files(_), do: {:error, :invalid_import}

  defp read_uploads(entries) do
    Enum.reduce_while(entries, {:ok, [], 0}, fn
      {path, %Plug.Upload{path: temporary}}, {:ok, entries, total} ->
        with {:ok, path} <- portable_path(path),
             markdown = String.downcase(Path.extname(path)) == ".md",
             {:ok, data} <- read_upload(temporary, markdown, total) do
          {:cont,
           {:ok, [%{path: path, data: data, markdown: markdown} | entries],
            total + byte_size(data)}}
        else
          error -> {:halt, error}
        end

      _, _ ->
        {:halt, {:error, :invalid_import}}
    end)
  end

  defp portable_path(path) when is_binary(path) and byte_size(path) <= 1_200 do
    parts = String.split(path, "/")

    if length(parts) in 1..12 and Enum.all?(parts, &match?({:ok, _}, Paths.name(&1))) do
      {:ok, String.normalize(path, :nfc)}
    else
      {:error, :invalid_import_path}
    end
  end

  defp portable_path(_), do: {:error, :invalid_import_path}

  defp read_upload(path, markdown, total) do
    limit = if markdown, do: @markdown_bytes, else: @asset_bytes

    with {:ok, %File.Stat{type: :regular, size: size}} <- File.lstat(path),
         true <- size <= limit and total + size <= @import_bytes,
         {:ok, body} <- File.read(path),
         true <- byte_size(body) == size do
      if not markdown or String.valid?(body),
        do: {:ok, body},
        else: {:error, :invalid_import_encoding}
    else
      false -> {:error, :transfer_too_large}
      _ -> {:error, :invalid_import}
    end
  end

  defp ancestors(path) do
    {dirs, _} =
      path
      |> String.split("/")
      |> Enum.drop(-1)
      |> Enum.map_reduce("", fn part, current ->
        full = if current == "", do: part, else: current <> "/" <> part
        {full, full}
      end)

    dirs
  end

  defp duplicate_paths?(paths), do: length(paths) != MapSet.size(MapSet.new(paths, &Paths.key/1))
  defp markdown_path(path), do: Path.rootname(path) <> ".md"

  defp plan_books(target, name, parent, folders) do
    top = book(target, name, parent && parent.id)

    Enum.reduce(folders, %{"" => top}, fn path, books ->
      parent = Map.fetch!(books, folder(path))
      Map.put(books, path, book(Path.join(target, path), Path.basename(path), parent.id))
    end)
  end

  defp book(path, name, parent_id) do
    %{
      id: Ecto.UUID.generate(),
      relative_path: path,
      path_key: Paths.key(path),
      name: name,
      parent_id: parent_id
    }
  end

  defp folder(path) do
    case Path.dirname(path) do
      "." -> ""
      dir -> dir
    end
  end

  defp plan_assets(assets) do
    Map.new(assets, fn %{path: path, data: data} ->
      {id, attrs} = Attachments.prepare(Path.basename(path), data)
      {Paths.key(path), %{id: id, attrs: attrs, data: data}}
    end)
  end

  defp plan_notes(documents, books, assets) do
    Enum.reduce_while(documents, {:ok, []}, fn document, {:ok, notes} ->
      book = Map.fetch!(books, folder(document.path))
      name = document.path |> Path.basename() |> Path.rootname()

      case plan_note(document, book, name, assets) do
        {:ok, note} -> {:cont, {:ok, [note | notes]}}
        error -> {:halt, error}
      end
    end)
  end

  defp plan_note(document, book, name, assets) do
    with {:ok, title} <- Paths.name(name, 3),
         path = Path.join(book.relative_path, title <> ".md"),
         resolve = fn url -> asset_url(document.path, url, path, assets) end,
         {:ok, body} <- AttachmentLinks.remap(document.data, resolve, &html_asset?(&1, resolve)),
         true <- byte_size(body) <= @markdown_bytes,
         {:ok, refs} <- AttachmentLinks.references(body, path) do
      attrs =
        Map.merge(Library.contents(body), %{
          relative_path: path,
          path_key: Paths.key(path),
          notebook_id: book.id,
          title: title,
          revision: 1
        })

      {:ok, %{id: Ecto.UUID.generate(), attrs: attrs, data: body, refs: refs}}
    else
      false -> {:error, :transfer_too_large}
      error -> error
    end
  end

  defp asset_url(source, url, path, assets) do
    with [relative | _] <- String.split(url, ["?", "#"], parts: 2),
         true <-
           relative != "" and not String.starts_with?(relative, "/") and
             not Regex.match?(~r/\A[a-z][a-z0-9+.-]*:/i, relative),
         {:ok, parts} <- resolve_relative(source, relative),
         %{attrs: attrs} <- Map.get(assets, Paths.key(Enum.join(parts, "/"))) do
      suffix = binary_part(url, byte_size(relative), byte_size(url) - byte_size(relative))
      String.duplicate("../", length(Path.split(path)) - 1) <> attrs.relative_path <> suffix
    else
      _ -> nil
    end
  end

  defp resolve_relative(source, relative) do
    parts = relative |> URI.decode() |> String.split("/")
    base = source |> String.split("/") |> Enum.drop(-1) |> Enum.reverse()

    parts
    |> Enum.reduce_while({:ok, base}, fn
      "..", {:ok, [_ | rest]} ->
        {:cont, {:ok, rest}}

      ".", {:ok, _} = state ->
        {:cont, state}

      part, {:ok, stack} ->
        case Paths.name(part) do
          {:ok, name} -> {:cont, {:ok, [name | stack]}}
          _ -> {:halt, :invalid}
        end
    end)
    |> case do
      {:ok, parts} -> {:ok, Enum.reverse(parts)}
      other -> other
    end
  rescue
    ArgumentError -> :invalid
  end

  defp html_asset?(html, resolve) do
    ~r/\b(?:src|href)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/iu
    |> Regex.scan(html, capture: :all_but_first)
    |> Enum.any?(fn candidates -> Enum.any?(candidates, &(resolve.(&1) != nil)) end)
  end

  defp commit_import(root, target, books, notes, assets) do
    operation = Ecto.UUID.generate()
    stage = Paths.stage(operation)
    subdirs = Map.keys(books) |> Enum.reject(&(&1 == "")) |> Enum.sort()

    with :ok <- Paths.directory_stage(root, stage),
         :ok <- each_ok(subdirs, &Paths.directory_stage(root, Path.join(stage, &1))),
         :ok <-
           each_ok(
             notes,
             &Paths.write_stage(
               root,
               String.replace_prefix(&1.attrs.relative_path, target, stage),
               &1.data
             )
           ),
         {:ok, fingerprint} <- Paths.fingerprint(root, stage),
         {:ok, steps, attachment_rows} <- stage_assets(root, Map.values(assets)) do
      dir = Journal.transfer("mkdir", stage, target, fingerprint, fingerprint)

      book_rows =
        for dir <- ["" | subdirs],
            book = books[dir],
            do: Journal.mutation("insert", "notebook", book.id, Map.delete(book, :id))

      note_rows =
        Enum.flat_map(notes, fn note ->
          [
            Journal.mutation("insert", "note", note.id, note.attrs),
            Journal.attachment_refs(note.id, note.refs)
          ]
        end)

      Journal.run(
        root,
        operation,
        Journal.steps([dir | steps]),
        book_rows ++ attachment_rows ++ note_rows
      )
    end
  end

  defp each_ok(items, function) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case function.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp stage_assets(root, items) do
    Enum.reduce_while(items, {:ok, [], []}, fn asset, {:ok, steps, rows} ->
      stage = Paths.stage(Ecto.UUID.generate())
      hash = Paths.file_fingerprint(asset.attrs.content_hash)

      with :ok <- Paths.available(root, asset.attrs.relative_path),
           :ok <- Paths.write_stage(root, stage, asset.data) do
        publish = Journal.transfer("publish", stage, asset.attrs.relative_path, nil, hash)
        row = Journal.mutation("insert", "attachment", asset.id, asset.attrs)
        {:cont, {:ok, [publish | steps], [row | rows]}}
      else
        error -> {:halt, error}
      end
    end)
  end

  def export_markdown(root, params, access) do
    with {:ok, candidates, directories, name, single?} <- export_scope(params),
         {notes, skipped} <- exportable(candidates, single?),
         access = if(single? and Enum.any?(notes, & &1.key_envelope), do: access),
         true <- length(notes) + length(directories) <= @export_count,
         {:ok, documents, refs, total} <- export_notes(root, notes, access),
         {:ok, assets} <-
           export_assets(
             root,
             refs,
             total,
             @export_count - length(notes) - length(directories),
             access
           ),
         {:ok, {filename, mime, body} = archive} <-
           package(documents, directories, assets, name, single?) do
      if skipped == 0, do: {:ok, archive}, else: {:ok, {filename, mime, body, skipped}}
    else
      false -> {:error, :transfer_too_large}
      error -> error
    end
  end

  defp exportable(notes, true), do: {notes, 0}

  defp exportable(notes, false) do
    {plain, encrypted} = Enum.split_with(notes, &is_nil(&1.key_envelope))
    {plain, length(encrypted)}
  end

  defp export_scope(%{"note_id" => id}) do
    with {:ok, note} <- Library.fetch(Note, id), do: {:ok, [note], [], note.title, true}
  end

  defp export_scope(%{"notebook_id" => id}) do
    with {:ok, book} <- Library.fetch(Notebook, id) do
      paths =
        for item <- [book | Library.descendants(Notebook, book.relative_path)],
            do: item.relative_path

      {:ok, Library.descendants(Note, book.relative_path), paths, book.name, false}
    end
  end

  defp export_scope(_),
    do:
      {:ok, Repo.all(Note), Repo.all(from book in Notebook, select: book.relative_path), "MDNote",
       false}

  defp export_notes(root, notes, access) do
    Enum.reduce_while(notes, {:ok, [], MapSet.new(), 0}, fn note, {:ok, docs, ids, bytes} ->
      with {:ok, body} <- ProtectedNotes.read(root, note, access),
           true <- bytes + byte_size(body) <= @export_bytes,
           {:ok, refs} <- AttachmentLinks.references(body, note.relative_path) do
        {:cont,
         {:ok, [{String.to_charlist(note.relative_path), body} | docs],
          MapSet.union(ids, MapSet.new(refs)), bytes + byte_size(body)}}
      else
        false -> {:halt, {:error, :transfer_too_large}}
        error -> {:halt, error}
      end
    end)
  end

  defp export_assets(root, ids, bytes, slots, access) do
    if MapSet.size(ids) > slots do
      {:error, :transfer_too_large}
    else
      Enum.reduce_while(ids, {:ok, [], bytes}, fn id, {:ok, entries, bytes} ->
        with {:ok, asset, data} <- Attachments.read(root, id, nil, access),
             true <- bytes + byte_size(data) <= @export_bytes do
          {:cont,
           {:ok, [{String.to_charlist(asset.relative_path), data} | entries],
            bytes + byte_size(data)}}
        else
          false -> {:halt, {:error, :transfer_too_large}}
          {:error, :not_found} -> {:halt, {:error, :missing_export_attachment}}
          error -> {:halt, error}
        end
      end)
      |> case do
        {:ok, entries, _} -> {:ok, entries}
        error -> error
      end
    end
  end

  defp package([{_, body}], [], [], name, true), do: {:ok, {name <> ".md", "text/markdown", body}}

  defp package(documents, directories, assets, name, _single?) do
    dirs = for dir <- Enum.sort(directories), do: {String.to_charlist(dir <> "/"), <<>>}

    case :zip.create(~c"mdnote.zip", dirs ++ Enum.sort(documents) ++ Enum.sort(assets), [:memory]) do
      {:ok, {_, archive}} -> {:ok, {name <> ".zip", "application/zip", archive}}
      {:error, _} -> {:error, :export_failed}
    end
  end
end
