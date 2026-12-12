defmodule MDNote.Library do
  @moduledoc """
  Single-user notebooks and notes. Library operations run through the storage
  server so readers cannot observe the filesystem before metadata is committed.
  """

  import Ecto.Query

  alias MDNote.Library.{
    AttachmentLinks,
    Attachments,
    Journal,
    Note,
    Notebook,
    Paths,
    ProtectedNotes,
    Search,
    Server,
    Transfer,
    Trash
  }

  alias MDNote.Repo

  @notebook_fields [:id, :parent_id, :name, :relative_path, :inserted_at, :updated_at]
  @note_fields [
    :id,
    :notebook_id,
    :title,
    :relative_path,
    :excerpt,
    :revision,
    :favorite,
    :inserted_at,
    :updated_at
  ]
  @content_limit 8 * 1024 * 1024

  def list_notebooks, do: Server.run(:list_notebooks, [])
  def create_notebook(params), do: Server.run(:create_notebook, [params])
  def update_notebook(id, params), do: Server.run(:update_notebook, [id, params])
  def delete_notebook(id, recursive \\ false), do: Server.run(:delete_notebook, [id, recursive])

  def list_notes(params), do: Server.run(:list_notes, [params])
  def create_note(params), do: Server.run(:create_note, [params])
  def get_note(id), do: Server.run(:get_note, [id])
  def save_note(id, params, access \\ nil), do: Server.run(:save_note, [id, params, access])
  def enable_encryption(id, params), do: Server.run(:enable_encryption, [id, params])
  def disable_encryption(id, params), do: Server.run(:disable_encryption, [id, params])
  def unlock_note(id, password, session), do: Server.run(:unlock_note, [id, password, session])
  def update_note(id, params), do: Server.run(:update_note, [id, params])
  def copy_note(id, params), do: Server.run(:copy_note, [id, params])
  def delete_note(id), do: Server.run(:delete_note, [id])
  def favorite(id, selected), do: Server.run(:favorite, [id, selected])
  def list_trash, do: Server.run(:list_trash, [])
  def restore_trash(id, params), do: Server.run(:restore_trash, [id, params])
  def purge_trash(id), do: Server.run(:purge_trash, [id])
  def empty_trash, do: Server.run(:empty_trash, [])
  def import_markdown(params), do: Server.run(:import_markdown, [params])
  def export_markdown(params, access \\ nil), do: Server.run(:export_markdown, [params, access])
  def search(params), do: Server.run(:search, [params])
  def rebuild_search, do: Server.run(:rebuild_search, [])

  @doc false
  def perform(root, :search, [params]), do: Search.lookup(root, params)
  def perform(root, :rebuild_search, []), do: Search.rebuild(root)
  def perform(_root, :list_trash, []), do: Trash.list()
  def perform(root, :restore_trash, [id, params]), do: Trash.restore(root, id, params)
  def perform(root, :purge_trash, [id]), do: Trash.purge(root, id)
  def perform(root, :empty_trash, []), do: Trash.empty(root)
  def perform(root, :import_markdown, [params]), do: Transfer.import_markdown(root, params)

  def perform(root, :export_markdown, [params, access]),
    do: Transfer.export_markdown(root, params, access)

  def perform(root, :upload_attachment, [name, bytes, context]),
    do: Attachments.store(root, name, bytes, context)

  def perform(root, :get_attachment, [id, filename]), do: Attachments.read(root, id, filename)

  def perform(root, :get_attachment, [id, filename, access]),
    do: Attachments.read(root, id, filename, access)

  def perform(_root, :list_notebooks, []) do
    groups =
      from(notebook in Notebook, order_by: [asc: notebook.path_key])
      |> Repo.all()
      |> Enum.group_by(& &1.parent_id)

    counts =
      from(note in Note, group_by: note.notebook_id, select: {note.notebook_id, count(note.id)})
      |> Repo.all()
      |> Map.new()

    {:ok, notebook_tree(groups, counts, nil)}
  end

  def perform(root, :create_notebook, [params]) do
    with {:ok, name} <- Paths.name(params["name"]),
         {:ok, parent} <- optional_parent(params["parent_id"]),
         path = Path.join(notebook_path(parent), name),
         :ok <- available(root, path) do
      operation_id = Ecto.UUID.generate()
      id = Ecto.UUID.generate()
      staged = Paths.stage(operation_id)

      attrs = %{
        parent_id: parent_id(parent),
        name: name,
        relative_path: path,
        path_key: Paths.key(path)
      }

      fingerprint = Paths.empty_directory_fingerprint()

      with :ok <- Paths.directory_stage(root, staged),
           :ok <-
             Journal.run(
               root,
               operation_id,
               Journal.transfer("mkdir", staged, path, fingerprint, fingerprint),
               [Journal.mutation("insert", "notebook", id, attrs)]
             ) do
        {:ok, notebook_view(Repo.get!(Notebook, id))}
      end
    end
  end

  def perform(root, :update_notebook, [id, params]) do
    with {:ok, notebook} <- fetch(Notebook, id),
         {:ok, name} <- Paths.name(Map.get(params, "name", notebook.name)),
         {:ok, parent} <- optional_parent(Map.get(params, "parent_id", notebook.parent_id)),
         :ok <- check_move_parent(notebook, parent) do
      path = Path.join(notebook_path(parent), name)

      if path == notebook.relative_path do
        with {:ok, _} <- directory_fingerprint(root, path), do: {:ok, notebook_view(notebook)}
      else
        move_notebook(root, notebook, parent, name, path)
      end
    end
  end

  def perform(root, :delete_notebook, [id, true]) do
    with {:ok, notebook} <- fetch(Notebook, id) do
      children = descendants(Notebook, notebook.relative_path)
      notes = descendants(Note, notebook.relative_path)
      Trash.move_notebook(root, notebook, children, notes)
    end
  end

  def perform(root, :delete_notebook, [id, false]) do
    with {:ok, notebook} <- fetch(Notebook, id),
         :ok <- ensure_notebook_empty(root, notebook) do
      Trash.move_notebook(root, notebook, [], [])
    end
  end

  def perform(_root, :list_notes, [params]) do
    with {:ok, base} <- note_scope(params),
         {:ok, order} <- sort_order(params) do
      query = from(note in base, order_by: ^order)
      {:ok, query |> Repo.all() |> Enum.map(&note_view/1)}
    end
  end

  def perform(root, :create_note, [params]) do
    with {:ok, notebook} <- fetch(Notebook, params["notebook_id"]),
         {:ok, title} <- Paths.name(params["title"], 3),
         {:ok, body} <- markdown(Map.get(params, "content", "")) do
      insert_note(root, notebook, title, body)
    end
  end

  def perform(root, :get_note, [id]) do
    with {:ok, note} <- fetch(Note, id) do
      if note.key_envelope,
        do: {:ok, note_view(note)},
        else: note_with_content(root, note)
    end
  end

  def perform(root, :unlock_note, [id, password, session]) do
    with {:ok, note} <- fetch(Note, id),
         {:ok, body, token} <- ProtectedNotes.unlock(root, note, password, session) do
      {:ok, %{note: Map.put(note_view(note), :content, body), unlock: token}}
    end
  end

  def perform(root, :enable_encryption, [id, params]) do
    with {:ok, note} <- fetch(Note, id),
         :ok <- check_revision(note, params["base_revision"]),
         :ok <- ProtectedNotes.enable(root, note, params["password"], params["confirmation"]) do
      {:ok, note_view(Repo.get!(Note, note.id))}
    end
  end

  def perform(root, :disable_encryption, [id, params]) do
    with {:ok, note} <- fetch(Note, id),
         :ok <- check_revision(note, params["base_revision"]),
         :ok <- ProtectedNotes.disable(root, note, params["password"]) do
      note_with_content(root, Repo.get!(Note, note.id))
    end
  end

  def perform(root, :save_note, [id, params, access]) do
    with {:ok, note} <- fetch(Note, id),
         :ok <- check_revision(note, params["base_revision"]),
         {:ok, body} <- markdown(params["content"]),
         {:ok, previous} <- ProtectedNotes.read(root, note, access) do
      if previous == body,
        do: {:ok, note_view(note)},
        else: replace_note(root, note, body, access)
    end
  end

  def perform(root, :update_note, [id, params]) do
    with {:ok, note} <- fetch(Note, id),
         {:ok, notebook} <- fetch(Notebook, Map.get(params, "notebook_id", note.notebook_id)),
         {:ok, title} <- Paths.name(Map.get(params, "title", note.title), 3),
         :ok <- verify_note(root, note) do
      path = note_path(notebook, title)

      if path == note.relative_path do
        {:ok, note_view(note)}
      else
        attrs = %{
          notebook_id: notebook.id,
          title: title,
          relative_path: path,
          path_key: Paths.key(path),
          revision: note.revision + 1
        }

        fingerprint = Paths.file_fingerprint(note.content_hash)

        with :ok <- available(root, path),
             {:ok, replacements, content_attrs} <- rebase_note(root, note, path),
             :ok <-
               Journal.run(
                 root,
                 Ecto.UUID.generate(),
                 Journal.steps([
                   Journal.transfer("move", note.relative_path, path, fingerprint, fingerprint)
                   | replacements
                 ]),
                 [Journal.mutation("update", "note", note.id, Map.merge(attrs, content_attrs))]
               ) do
          {:ok, note_view(Repo.get!(Note, note.id))}
        end
      end
    end
  end

  def perform(root, :copy_note, [id, params]) do
    with {:ok, source} <- fetch(Note, id),
         :ok <- can_copy(source),
         {:ok, notebook} <- fetch(Notebook, Map.get(params, "notebook_id", source.notebook_id)),
         {:ok, body} <- read_note(root, source),
         {:ok, title} <- copy_title(root, notebook, source.title, params),
         {:ok, rebased} <-
           AttachmentLinks.rebase(body, source.relative_path, note_path(notebook, title)) do
      insert_note(root, notebook, title, rebased)
    end
  end

  def perform(root, :delete_note, [id]) do
    with {:ok, note} <- fetch(Note, id), do: Trash.move_note(root, note)
  end

  def perform(_root, :favorite, [id, selected]) when is_boolean(selected) do
    with {:ok, note} <- fetch(Note, id) do
      Repo.update_all(from(item in Note, where: item.id == ^note.id), set: [favorite: selected])
      {:ok, note_view(%{note | favorite: selected})}
    end
  end

  def perform(_root, :favorite, [_id, _selected]), do: {:error, :invalid_favorite}

  defp insert_note(root, notebook, title, body) do
    id = Ecto.UUID.generate()
    operation_id = Ecto.UUID.generate()
    path = note_path(notebook, title)
    staged = Paths.stage(operation_id)

    attrs =
      contents(body)
      |> Map.merge(%{
        title: title,
        notebook_id: notebook.id,
        relative_path: path,
        path_key: Paths.key(path),
        revision: 1
      })

    with :ok <- available(root, path),
         {:ok, references} <- AttachmentLinks.references(body, path),
         :ok <- ProtectedNotes.allow_plain_refs(references),
         :ok <- Paths.write_stage(root, staged, body),
         :ok <-
           Journal.run(
             root,
             operation_id,
             Journal.transfer(
               "publish",
               staged,
               path,
               nil,
               Paths.file_fingerprint(attrs.content_hash)
             ),
             [
               Journal.mutation("insert", "note", id, attrs),
               Journal.attachment_refs(id, references)
             ]
           ) do
      {:ok, note_view(Repo.get!(Note, id))}
    end
  end

  defp replace_note(root, note, body, access) do
    operation_id = Ecto.UUID.generate()
    staged = Paths.stage(operation_id)

    with {:ok, stored, excerpt, references} <- ProtectedNotes.store_body(note, body, access),
         attrs = %{
           content_hash: Paths.digest(stored),
           excerpt: excerpt,
           revision: note.revision + 1
         },
         :ok <- Paths.write_stage(root, staged, stored),
         :ok <-
           Journal.run(
             root,
             operation_id,
             Journal.transfer(
               "replace",
               staged,
               note.relative_path,
               Paths.file_fingerprint(note.content_hash),
               Paths.file_fingerprint(attrs.content_hash)
             ),
             [
               Journal.mutation("update", "note", note.id, attrs),
               Journal.attachment_refs(note.id, references)
             ]
           ) do
      {:ok, note_view(Repo.get!(Note, note.id))}
    end
  end

  defp move_notebook(root, notebook, parent, name, target) do
    source = notebook.relative_path
    children = descendants(Notebook, source)
    notes = descendants(Note, source)

    with :ok <- available(root, target),
         :ok <- verify_notes(root, notes),
         {:ok, fingerprint} <- directory_fingerprint(root, source),
         {:ok, replacements, note_mutations} <- move_notes(root, notes, source, target),
         :ok <-
           Journal.run(
             root,
             Ecto.UUID.generate(),
             Journal.steps([
               Journal.transfer("move", source, target, fingerprint, fingerprint) | replacements
             ]),
             move_mutations(notebook, parent, name, target, children) ++ note_mutations
           ) do
      {:ok, notebook_view(Repo.get!(Notebook, notebook.id))}
    end
  end

  defp move_mutations(notebook, parent, name, target, children) do
    source = notebook.relative_path

    top =
      Journal.mutation("update", "notebook", notebook.id, %{
        parent_id: parent_id(parent),
        name: name,
        relative_path: target,
        path_key: Paths.key(target)
      })

    child_moves =
      Enum.map(children, fn child ->
        Journal.mutation(
          "update",
          "notebook",
          child.id,
          moved_path(child.relative_path, source, target)
        )
      end)

    [top | child_moves]
  end

  defp move_notes(root, notes, source, target) do
    Enum.reduce_while(notes, {:ok, [], []}, fn note, {:ok, steps, mutations} ->
      path = moved_path(note.relative_path, source, target)

      case rebase_note(root, note, path.relative_path) do
        {:ok, replacements, contents} ->
          attrs = path |> Map.merge(contents) |> Map.put(:revision, note.revision + 1)
          mutation = Journal.mutation("update", "note", note.id, attrs)
          {:cont, {:ok, replacements ++ steps, [mutation | mutations]}}

        error ->
          {:halt, error}
      end
    end)
  end

  defp rebase_note(_root, %{key_envelope: envelope}, _target) when is_binary(envelope),
    do: {:ok, [], %{}}

  defp rebase_note(root, note, target) do
    if length(Path.split(note.relative_path)) == length(Path.split(target)) do
      {:ok, [], %{}}
    else
      with {:ok, body} <- read_note(root, note),
           {:ok, rebased} <- AttachmentLinks.rebase(body, note.relative_path, target) do
        if body == rebased, do: {:ok, [], %{}}, else: stage_rebase(root, note, target, rebased)
      end
    end
  end

  defp stage_rebase(root, note, target, body) do
    staged = Paths.stage(Ecto.UUID.generate())
    attrs = contents(body)

    with :ok <- Paths.write_stage(root, staged, body) do
      replace =
        Journal.transfer(
          "replace",
          staged,
          target,
          Paths.file_fingerprint(note.content_hash),
          Paths.file_fingerprint(attrs.content_hash)
        )

      {:ok, [replace], attrs}
    end
  end

  defp moved_path(path, source, target) do
    path = target <> String.replace_prefix(path, source, "")
    %{relative_path: path, path_key: Paths.key(path)}
  end

  @doc false
  def descendants(schema, path) do
    prefix = path <> "/"

    Repo.all(
      from row in schema,
        where: fragment("substr(?, 1, length(?)) = ?", row.relative_path, ^prefix, ^prefix),
        order_by: [asc: row.relative_path]
    )
  end

  defp ensure_notebook_empty(root, notebook) do
    empty = Paths.empty_directory_fingerprint()

    with false <- Repo.exists?(from item in Notebook, where: item.parent_id == ^notebook.id),
         false <- Repo.exists?(from item in Note, where: item.notebook_id == ^notebook.id),
         {:ok, ^empty} <- directory_fingerprint(root, notebook.relative_path) do
      :ok
    else
      true -> {:error, :notebook_not_empty}
      {:ok, _} -> {:error, :notebook_not_empty}
      error -> error
    end
  end

  defp directory_fingerprint(root, path) do
    case Paths.fingerprint(root, path) do
      {:ok, "directory:" <> _ = fingerprint} -> {:ok, fingerprint}
      {:ok, _} -> {:error, :external_change}
      error -> error
    end
  end

  defp verify_notes(root, notes) do
    Enum.reduce_while(notes, :ok, fn note, :ok ->
      case verify_note(root, note) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp verify_note(root, note) do
    expected = Paths.file_fingerprint(note.content_hash)

    case Paths.fingerprint(root, note.relative_path) do
      {:ok, ^expected} -> :ok
      {:ok, _} -> {:error, :external_change}
      error -> error
    end
  end

  @doc false
  def available(root, path) do
    key = Paths.key(path)

    if Repo.exists?(from item in Notebook, where: item.path_key == ^key) or
         Repo.exists?(from item in Note, where: item.path_key == ^key) do
      {:error, :name_conflict}
    else
      Paths.available(root, path)
    end
  end

  defp check_move_parent(_notebook, nil), do: :ok

  defp check_move_parent(notebook, parent) do
    if parent.id == notebook.id or
         String.starts_with?(parent.relative_path, notebook.relative_path <> "/"),
       do: {:error, :notebook_cycle},
       else: :ok
  end

  defp check_revision(note, revision) when is_integer(revision) and revision > 0 do
    if note.revision == revision,
      do: :ok,
      else: {:error, {:revision_conflict, note.revision}}
  end

  defp check_revision(_note, _revision), do: {:error, :invalid_revision}

  defp copy_title(root, notebook, title, params) do
    if Map.has_key?(params, "title"),
      do: Paths.name(params["title"], 3),
      else: next_copy_title(root, notebook, title, 1)
  end

  defp next_copy_title(root, notebook, title, n) do
    suffix = if n == 1, do: " (副本)", else: " (副本 #{n})"
    prefix = trim_bytes(title, 177 - byte_size(suffix))
    copy = String.trim_trailing(prefix) <> suffix

    case available(root, note_path(notebook, copy)) do
      :ok -> {:ok, copy}
      {:error, :name_conflict} -> next_copy_title(root, notebook, title, n + 1)
      error -> error
    end
  end

  defp trim_bytes(title, limit) when byte_size(title) <= limit, do: title
  defp trim_bytes(title, limit), do: title |> String.slice(0..-2//1) |> trim_bytes(limit)

  defp sort_order(params) do
    case Map.get(params, "sort", "updated_at") do
      "updated_at" -> {:ok, [desc: :updated_at, asc: :id]}
      "created_at" -> {:ok, [desc: :inserted_at, asc: :id]}
      "title" -> {:ok, [asc: :title, asc: :id]}
      _ -> {:error, :invalid_sort}
    end
  end

  defp note_scope(params) do
    case {params["view"], params["notebook_id"]} do
      {view, nil} when view in [nil, "all"] ->
        {:ok, Note}

      {"recent", nil} ->
        recent = from(note in Note, order_by: [desc: note.updated_at, asc: note.id], limit: 50)
        {:ok, subquery(recent)}

      {"favorites", nil} ->
        {:ok, from(note in Note, where: note.favorite)}

      {view, id} when view in [nil, "notebook"] and not is_nil(id) ->
        with {:ok, notebook} <- fetch(Notebook, id) do
          {:ok, from(note in Note, where: note.notebook_id == ^notebook.id)}
        end

      _ ->
        {:error, :invalid_view}
    end
  end

  defp markdown(value) when is_binary(value) and byte_size(value) <= @content_limit do
    if String.valid?(value), do: {:ok, value}, else: {:error, :invalid_content}
  end

  defp markdown(value) when is_binary(value), do: {:error, :content_too_large}
  defp markdown(_), do: {:error, :invalid_content}

  defp check_id(id), do: Ecto.UUID.cast(id)

  @doc false
  def fetch(schema, id) do
    with {:ok, uuid} <- check_id(id),
         %{id: ^uuid} = record <- Repo.get(schema, uuid) do
      {:ok, record}
    else
      _ -> {:error, :not_found}
    end
  end

  defp optional_parent(nil), do: {:ok, nil}
  defp optional_parent(id), do: fetch(Notebook, id)
  defp parent_id(nil), do: nil
  defp parent_id(notebook), do: notebook.id
  defp notebook_path(nil), do: Paths.notebooks()
  defp notebook_path(notebook), do: notebook.relative_path

  defp note_path(notebook, title), do: Path.join(notebook.relative_path, title <> ".md")
  defp read_note(root, note), do: Paths.read_note(root, note.relative_path, note.content_hash)
  defp can_copy(%{key_envelope: nil}), do: :ok
  defp can_copy(_), do: {:error, :encrypted_copy}

  defp note_with_content(root, note) do
    with {:ok, body} <- read_note(root, note), do: {:ok, Map.put(note_view(note), :content, body)}
  end

  @doc false
  def contents(body) do
    %{
      content_hash: Paths.digest(body),
      excerpt: body |> String.trim_leading() |> String.slice(0, 160)
    }
  end

  defp note_view(note),
    do: note |> Map.take(@note_fields) |> Map.put(:encrypted, not is_nil(note.key_envelope))

  defp notebook_view(notebook), do: Map.take(notebook, @notebook_fields)

  defp notebook_tree(groups, counts, parent_id) do
    Enum.map(Map.get(groups, parent_id, []), fn notebook ->
      notebook
      |> notebook_view()
      |> Map.put(:note_count, Map.get(counts, notebook.id, 0))
      |> Map.put(:children, notebook_tree(groups, counts, notebook.id))
    end)
  end
end
