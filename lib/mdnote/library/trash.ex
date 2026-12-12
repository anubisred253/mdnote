defmodule MDNote.Library.Trash.Entry do
  @moduledoc false
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "trash_entries" do
    field :kind, :string
    field :original_path, :string
    field :manifest, :map
    field :fingerprint, :string
    timestamps()
  end
end

defmodule MDNote.Library.Trash do
  @moduledoc false
  import Ecto.Query
  alias MDNote.Library
  alias MDNote.Library.{AttachmentLinks, Journal, Notebook, Paths}
  alias MDNote.Library.{NoteGrants, ProtectedNotes}
  alias MDNote.Library.Trash.Entry
  alias MDNote.Repo

  @book_fields ~w(id name parent_id relative_path inserted_at)a
  @note_fields ~w(id title notebook_id relative_path inserted_at revision content_hash favorite key_envelope)a

  def referenced_assets(_root, []), do: {:ok, MapSet.new()}

  def referenced_assets(root, ids) do
    pending = MapSet.new(ids)

    notes =
      for entry <- Repo.all(Entry),
          note <- entry.manifest["notes"],
          is_nil(note["key_envelope"]),
          do: {entry, note}

    Enum.reduce_while(notes, {:ok, MapSet.new()}, fn {entry, note}, {:ok, shared} ->
      stored = relocated(note["relative_path"], entry.original_path, Paths.trash(entry.id))

      with {:ok, bytes} <- Paths.read_note(root, stored, note["content_hash"]),
           {:ok, refs} <- AttachmentLinks.references(bytes, note["relative_path"]) do
        shared = MapSet.union(shared, MapSet.intersection(pending, MapSet.new(refs)))
        if shared == pending, do: {:halt, {:ok, shared}}, else: {:cont, {:ok, shared}}
      else
        error -> {:halt, error}
      end
    end)
  end

  def list do
    entries =
      Repo.all(from entry in Entry, order_by: [desc: entry.inserted_at, asc: entry.id])
      |> Enum.map(fn entry ->
        %{
          id: entry.id,
          kind: entry.kind,
          original_path: entry.original_path,
          name: entry.manifest["name"],
          parent_id: entry.manifest["parent_id"],
          notes_count: length(entry.manifest["notes"]),
          trashed_at: entry.inserted_at
        }
      end)

    {:ok, entries}
  end

  def move_note(root, note) do
    manifest = manifest(note.title, note.notebook_id, [], [note])
    fingerprint = Paths.file_fingerprint(note.content_hash)
    move(root, "note", note.relative_path, fingerprint, manifest)
  end

  def move_notebook(root, notebook, children, notes) do
    books = [notebook | children]
    files = Map.new(notes, &{&1.relative_path, Paths.file_fingerprint(&1.content_hash)})
    dirs = Enum.map(children, & &1.relative_path)
    fingerprint = Paths.tree_fingerprint(notebook.relative_path, dirs, files)
    manifest = manifest(notebook.name, notebook.parent_id, books, notes)
    move(root, "notebook", notebook.relative_path, fingerprint, manifest)
  end

  defp manifest(name, parent, books, notes) do
    %{
      "name" => name,
      "parent_id" => parent,
      "notebooks" => Enum.map(books, &snapshot(&1, @book_fields)),
      "notes" => Enum.map(notes, &snapshot(&1, @note_fields))
    }
  end

  defp snapshot(record, fields) do
    Map.new(fields, fn
      :inserted_at -> {"inserted_at", DateTime.to_iso8601(record.inserted_at)}
      field -> {Atom.to_string(field), Map.fetch!(record, field)}
    end)
  end

  defp move(root, kind, source, expected, manifest) do
    id = Ecto.UUID.generate()

    with :ok <- verify(root, source, expected) do
      notes = for note <- manifest["notes"], do: Journal.mutation("delete", "note", note["id"])

      books =
        for book <- Enum.reverse(manifest["notebooks"]),
            do: Journal.mutation("delete", "notebook", book["id"])

      entry =
        Journal.mutation("insert", "trash", id, %{
          kind: kind,
          original_path: source,
          manifest: manifest,
          fingerprint: expected
        })

      with :ok <-
             Journal.run(
               root,
               id,
               Journal.transfer("move", source, Paths.trash(id), expected, expected),
               [entry | notes ++ books]
             ) do
        Enum.each(manifest["notes"], &NoteGrants.revoke_note(&1["id"]))
        :ok
      end
    end
  end

  def restore(root, id, params) do
    with {:ok, entry} <- Library.fetch(Entry, id),
         source = Paths.trash(entry.id),
         :ok <- verify(root, source, entry.fingerprint),
         {:ok, parent} <- parent(entry, params),
         {:ok, name} <- Paths.name(Map.get(params, "name", entry.manifest["name"]), suffix(entry)),
         target = destination(entry, parent, name),
         :ok <- Library.available(root, target),
         {:ok, rewrites, notes} <- restore_notes(root, entry, source, target, parent, name) do
      moved = Journal.transfer("move", source, target, entry.fingerprint, entry.fingerprint)
      books = restore_books(entry, target, parent, name)
      mutations = books ++ notes ++ [Journal.mutation("delete", "trash", entry.id)]

      Journal.run(root, Ecto.UUID.generate(), Journal.steps([moved | rewrites]), mutations)
    end
  end

  defp suffix(%Entry{kind: "note"}), do: 3
  defp suffix(%Entry{kind: "notebook"}), do: 0

  defp parent(entry, params) do
    case Map.get(params, "parent_id", entry.manifest["parent_id"]) do
      nil when entry.kind == "notebook" ->
        {:ok, nil}

      id ->
        case Library.fetch(Notebook, id) do
          {:ok, parent} -> {:ok, parent}
          {:error, :not_found} -> {:error, :restore_destination_required}
        end
    end
  end

  defp destination(%Entry{kind: "note"}, parent, name),
    do: Path.join(parent.relative_path, name <> ".md")

  defp destination(%Entry{kind: "notebook"}, parent, name),
    do: Path.join(if(parent, do: parent.relative_path, else: Paths.notebooks()), name)

  defp restore_books(%Entry{manifest: %{"notebooks" => []}}, _, _, _), do: []

  defp restore_books(entry, target, parent, name) do
    [top | children] = entry.manifest["notebooks"]
    top_attrs = %{name: name, parent_id: parent && parent.id, inserted_at: top["inserted_at"]}
    first = insert("notebook", top["id"], target, top_attrs)

    rest =
      for book <- children do
        path = relocated(book["relative_path"], entry.original_path, target)

        insert("notebook", book["id"], path, %{
          parent_id: book["parent_id"],
          name: book["name"],
          inserted_at: book["inserted_at"]
        })
      end

    [first | rest]
  end

  defp restore_notes(root, entry, source, target, parent, name) do
    Enum.reduce_while(entry.manifest["notes"], {:ok, [], []}, fn note, {:ok, steps, mutations} ->
      original = note["relative_path"]
      stored = relocated(original, entry.original_path, source)
      path = relocated(original, entry.original_path, target)

      case restore_note(root, note, stored, path) do
        {:ok, replacements, attrs, refs} ->
          attrs =
            Map.merge(attrs, %{
              title: if(entry.kind == "note", do: name, else: note["title"]),
              notebook_id: if(entry.kind == "note", do: parent.id, else: note["notebook_id"]),
              revision: note["revision"] + 1,
              favorite: note["favorite"],
              inserted_at: note["inserted_at"]
            })

          updates = [
            insert("note", note["id"], path, attrs),
            Journal.attachment_refs(note["id"], refs)
          ]

          {:cont, {:ok, replacements ++ steps, updates ++ mutations}}

        error ->
          {:halt, error}
      end
    end)
  end

  defp restore_note(_root, %{"key_envelope" => envelope} = note, _stored, _path)
       when is_binary(envelope) do
    refs = Enum.map(ProtectedNotes.owned_assets(note["id"]), & &1.id)
    {:ok, [], %{key_envelope: envelope, content_hash: note["content_hash"], excerpt: ""}, refs}
  end

  defp restore_note(root, note, stored, path) do
    with {:ok, original} <- Paths.read_note(root, stored, note["content_hash"]),
         {:ok, body} <- AttachmentLinks.rebase(original, note["relative_path"], path),
         {:ok, refs} <- AttachmentLinks.references(body, path),
         :ok <- ProtectedNotes.allow_plain_refs(refs) do
      attrs = Library.contents(body)

      if body == original do
        {:ok, [], attrs, refs}
      else
        staged = Paths.stage(Ecto.UUID.generate())

        with :ok <- Paths.write_stage(root, staged, body) do
          step =
            Journal.transfer(
              "replace",
              staged,
              path,
              Paths.file_fingerprint(note["content_hash"]),
              Paths.file_fingerprint(attrs.content_hash)
            )

          {:ok, [step], attrs, refs}
        end
      end
    end
  end

  defp insert(entity, id, path, attrs),
    do:
      Journal.mutation(
        "insert",
        entity,
        id,
        Map.merge(attrs, %{relative_path: path, path_key: Paths.key(path)})
      )

  def purge(root, id) do
    with {:ok, entry} <- Library.fetch(Entry, id), do: purge_entries(root, [entry])
  end

  def empty(root), do: purge_entries(root, Repo.all(Entry))

  defp purge_entries(_root, []), do: :ok

  defp purge_entries(root, entries) do
    plans =
      Enum.reduce_while(entries, {:ok, []}, fn entry, {:ok, plans} ->
        case verify(root, Paths.trash(entry.id), entry.fingerprint) do
          :ok -> {:cont, {:ok, [purge_plan(entry) | plans]}}
          error -> {:halt, error}
        end
      end)

    with {:ok, plans} <- plans do
      {transfers, mutations} = Enum.unzip(plans)

      Journal.run(
        root,
        Ecto.UUID.generate(),
        Journal.steps(Enum.concat(transfers)),
        Enum.concat(mutations)
      )
    end
  end

  defp purge_plan(entry) do
    files =
      for note <- entry.manifest["notes"],
          do: {note["relative_path"], Paths.file_fingerprint(note["content_hash"])}

    dirs =
      for book <- Enum.reverse(entry.manifest["notebooks"]),
          do: {book["relative_path"], Paths.empty_directory_fingerprint()}

    removals =
      for {path, fingerprint} <- files ++ dirs do
        source = relocated(path, entry.original_path, Paths.trash(entry.id))

        Journal.transfer(
          "park",
          source,
          Paths.quarantine(Ecto.UUID.generate()),
          fingerprint,
          fingerprint
        )
      end

    assets =
      for note <- entry.manifest["notes"],
          is_binary(note["key_envelope"]),
          asset <- ProtectedNotes.owned_assets(note["id"]),
          do: asset

    asset_steps =
      for asset <- assets do
        fingerprint = Paths.file_fingerprint(asset.content_hash)

        Journal.transfer(
          "park",
          asset.relative_path,
          Paths.quarantine(Ecto.UUID.generate()),
          fingerprint,
          fingerprint
        )
      end

    mutations =
      for asset <- assets, do: Journal.mutation("delete", "attachment", asset.id)

    {removals ++ asset_steps, [Journal.mutation("delete", "trash", entry.id) | mutations]}
  end

  defp relocated(path, source, target), do: String.replace_prefix(path, source, target)

  defp verify(root, path, expected) do
    case Paths.fingerprint(root, path) do
      {:ok, ^expected} -> :ok
      {:ok, _} -> {:error, :external_change}
      error -> error
    end
  end
end
