defmodule MDNote.Library.Search.Entry do
  @moduledoc false

  use Ecto.Schema

  @primary_key {:note_id, :binary_id, autogenerate: false}

  schema "note_search_entries" do
    field :title_folded, :string
    field :body_folded, :string
    field :content_hash, :string
    field :indexed, :boolean
  end
end

defmodule MDNote.Library.Search do
  @moduledoc false

  import Ecto.Query
  alias MDNote.Library.{Note, Notebook, Paths}
  alias MDNote.Library.Search.Entry
  alias MDNote.Repo

  @page_size 50
  @query_limit 256
  @term_limit 12

  def lookup(root, params) when is_map(params) do
    with {:ok, terms, phrase} <- terms(params["q"]),
         {:ok, offset} <- offset(Map.get(params, "offset", "0")) do
      if terms == [] do
        {:ok, %{results: [], has_more: false, skipped: 0}}
      else
        with :ok <- backfill(root) do
          {rows, extra} = Enum.split(find(terms, phrase, offset), @page_size)
          {:ok, %{results: rows, has_more: extra != [], skipped: skipped()}}
        end
      end
    end
  rescue
    _error in [Exqlite.Error, DBConnection.ConnectionError] -> {:error, :search_index_unavailable}
  end

  def rebuild(root) do
    Repo.transact(fn ->
      Repo.delete_all(Entry)

      with :ok <- project(root, Repo.all(Note), :scan) do
        omitted = skipped()
        {:ok, %{indexed: Repo.aggregate(Note, :count) - omitted, skipped: omitted}}
      end
    end)
  rescue
    _error in [Exqlite.Error, DBConnection.ConnectionError] -> {:error, :search_index_unavailable}
  end

  def project_notes(root, ids) do
    Enum.reduce_while(ids, :ok, fn id, :ok ->
      result =
        case Repo.get(Note, id) do
          nil ->
            Repo.delete_all(from entry in Entry, where: entry.note_id == ^id)
            :ok

          note ->
            project_note(root, note, :commit)
        end

      continue(result)
    end)
  end

  defp terms(value) when is_binary(value) and byte_size(value) <= @query_limit do
    if String.valid?(value) do
      terms = value |> fold() |> String.split()

      if length(terms) <= @term_limit,
        do: {:ok, Enum.uniq(terms), Enum.join(terms, " ")},
        else: {:error, :invalid_search}
    else
      {:error, :invalid_search}
    end
  end

  defp terms(_), do: {:error, :invalid_search}

  defp offset(value) when is_binary(value) and byte_size(value) <= 8 do
    case Integer.parse(value) do
      {offset, ""} when offset in 0..1_000_000 -> {:ok, offset}
      _ -> {:error, :invalid_search}
    end
  end

  defp offset(_), do: {:error, :invalid_search}

  defp backfill(root) do
    missing =
      Repo.all(
        from note in Note,
          left_join: entry in Entry,
          on: note.id == entry.note_id,
          where: is_nil(entry.note_id) or entry.content_hash != note.content_hash
      )

    if missing == [], do: :ok, else: project(root, missing, :scan)
  end

  defp project(root, notes, mode) do
    Enum.reduce_while(notes, :ok, fn note, :ok -> continue(project_note(root, note, mode)) end)
  end

  defp continue(:ok), do: {:cont, :ok}
  defp continue({:error, _} = error), do: {:halt, error}

  defp project_note(_root, %{key_envelope: envelope} = note, _mode) when is_binary(envelope),
    do: write_entry(note, fold(note.title), "", true)

  defp project_note(root, note, mode) do
    title = fold(note.title)

    case Repo.get(Entry, note.id) do
      %Entry{indexed: true, content_hash: hash, title_folded: ^title}
      when hash == note.content_hash ->
        :ok

      %Entry{indexed: true, content_hash: hash} = entry when hash == note.content_hash ->
        entry |> Ecto.Changeset.change(title_folded: title) |> Repo.update!()
        :ok

      _ ->
        scan_note(root, note, title, mode)
    end
  end

  defp scan_note(root, note, title, mode) do
    case Paths.read_note(root, note.relative_path, note.content_hash) do
      {:ok, body} ->
        write_entry(note, title, fold(body), true)

      {:error, reason}
      when mode == :scan and reason in [:external_change, :unsafe_path, :enoent, :enotdir] ->
        write_entry(note, title, "", false)

      {:error, _reason} ->
        {:error, :search_index_unavailable}
    end
  end

  defp write_entry(note, title, body, indexed) do
    Repo.insert!(
      %Entry{
        note_id: note.id,
        content_hash: note.content_hash,
        title_folded: title,
        body_folded: body,
        indexed: indexed
      },
      conflict_target: :note_id,
      on_conflict: {:replace, [:content_hash, :title_folded, :body_folded, :indexed]}
    )

    :ok
  end

  defp find(terms, phrase, offset) do
    contains =
      Enum.reduce(terms, dynamic(true), fn term, previous ->
        dynamic(
          [entry],
          ^previous and
            (fragment("instr(?, ?) > 0", entry.title_folded, ^term) or
               (is_nil(as(:note).key_envelope) and
                  fragment("instr(?, ?) > 0", entry.body_folded, ^term)))
        )
      end)

    Repo.all(
      from entry in Entry,
        join: note in Note,
        as: :note,
        on: note.id == entry.note_id,
        join: notebook in Notebook,
        on: notebook.id == note.notebook_id,
        where: entry.indexed and entry.content_hash == note.content_hash,
        where: ^contains,
        order_by: [
          desc: fragment("instr(?, ?) > 0", entry.title_folded, ^phrase),
          desc: note.updated_at,
          asc: note.id
        ],
        select: %{
          id: note.id,
          title: note.title,
          notebook_id: note.notebook_id,
          notebook_path: notebook.relative_path,
          relative_path: note.relative_path,
          excerpt:
            fragment("CASE WHEN ? IS NULL THEN ? ELSE '' END", note.key_envelope, note.excerpt),
          encrypted: not is_nil(note.key_envelope),
          revision: note.revision,
          favorite: note.favorite,
          updated_at: note.updated_at
        },
        offset: ^offset,
        limit: ^(@page_size + 1)
    )
  end

  defp skipped do
    Repo.aggregate(
      from(entry in Entry,
        join: note in Note,
        on: note.id == entry.note_id and note.content_hash == entry.content_hash,
        where: not entry.indexed
      ),
      :count
    )
  end

  defp fold(text),
    do: text |> String.normalize(:nfc) |> String.downcase() |> String.normalize(:nfc)
end
