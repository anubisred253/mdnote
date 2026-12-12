defmodule MDNote.Library.Journal do
  @moduledoc false

  import Ecto.Query
  require Logger

  alias MDNote.Library.{Attachment, Note, NoteAttachment, Notebook, Operation, Paths, Search}
  alias MDNote.Library.Trash.Entry, as: TrashEntry
  alias MDNote.Repo

  @fields %{
    Notebook => [:parent_id, :name, :relative_path, :path_key, :inserted_at],
    Note => [
      :notebook_id,
      :title,
      :relative_path,
      :path_key,
      :excerpt,
      :revision,
      :content_hash,
      :favorite,
      :key_envelope,
      :inserted_at
    ],
    Attachment => [
      :original_name,
      :relative_path,
      :mime_type,
      :size,
      :content_hash,
      :private_note_id
    ],
    TrashEntry => [:kind, :original_path, :manifest, :fingerprint]
  }

  def mutation(action, entity, id, attrs \\ %{}) do
    %{
      "action" => action,
      "entity" => entity,
      "id" => id,
      "attrs" => Map.new(attrs, fn {key, value} -> {Atom.to_string(key), value} end)
    }
  end

  def transfer(mode, source, target, before, after_state) do
    %{
      "mode" => mode,
      "source" => source,
      "target" => target,
      "before" => before,
      "after" => after_state
    }
  end

  def steps([only]), do: only
  def steps(transfers), do: %{"transfers" => transfers, "completed" => 0}

  def attachment_refs(note_id, ids) do
    %{"action" => "attachment_refs", "id" => note_id, "ids" => ids}
  end

  def record(id, filesystem, mutations) do
    Repo.insert(%Operation{
      id: id,
      filesystem: filesystem,
      mutations: %{"entries" => mutations},
      state: "pending"
    })
  end

  def run(root, id, filesystem, mutations) do
    with {:ok, operation} <- record(id, filesystem, mutations),
         {:ok, applied} <- apply_and_commit(root, operation),
         {:ok, committed} <- commit_index(root, applied) do
      case cleanup(root, committed) do
        :ok -> :ok
        {:error, reason} -> log_blocked(committed, reason)
      end

      # Metadata and the committed marker are already durable.
      :ok
    else
      {:error, :search_index_unavailable} = error ->
        Logger.error(
          "Library operation #{id} committed its files and metadata; index update pending"
        )

        error

      {:error, reason} ->
        Logger.error("Library operation #{id} could not finish (#{reason_label(reason)})")
        {:error, :storage_unavailable}
    end
  end

  def recover(root) do
    from(operation in Operation, order_by: [asc: operation.inserted_at, asc: operation.id])
    |> Repo.all()
    |> Enum.reduce_while(:ok, fn operation, :ok ->
      case recover_operation(root, operation) do
        :ok ->
          {:cont, :ok}

        {:error, :search_index_unavailable} ->
          log_blocked(operation, :search_index_unavailable)

          if Repo.exists?(from outstanding in Operation, where: outstanding.state == "pending"),
            do: {:halt, {:error, :recovery_required}},
            else: {:halt, {:error, :search_index_unavailable}}

        {:error, reason} ->
          log_blocked(operation, reason)
          {:halt, {:error, :recovery_required}}
      end
    end)
  end

  def report_unclaimed_stages(root) do
    with {:ok, path} <- Paths.resolve(root, Paths.stage("placeholder")),
         {:ok, names} <- File.ls(Path.dirname(path)) do
      count = Enum.count(names, &Regex.match?(~r/\A[0-9a-f-]{36}\.stage\z/, &1))

      if count > 0 do
        Logger.warning("Library retained #{count} unclaimed staging artifact(s) for inspection")
      end
    end
  end

  def apply_filesystem(root, %Operation{filesystem: filesystem}) do
    %{
      "mode" => mode,
      "source" => source,
      "target" => target,
      "before" => before,
      "after" => after_state
    } = filesystem

    expected_source = if mode in ["publish", "replace"], do: after_state, else: before
    remaining_source = if mode == "publish", do: expected_source

    with {:ok, found_source} <- Paths.fingerprint(root, source),
         {:ok, found_target} <- Paths.fingerprint(root, target),
         :ok <-
           advance(
             root,
             mode,
             source,
             target,
             {found_source, found_target},
             {expected_source, before_target(mode, before)},
             {remaining_source, after_state}
           ),
         {:ok, ^remaining_source} <- Paths.fingerprint(root, source),
         {:ok, ^after_state} <- Paths.fingerprint(root, target) do
      :ok
    else
      {:ok, _unexpected} -> {:error, :unexpected_filesystem_state}
      error -> error
    end
  end

  defp advance(root, _mode, source, target, completed, _before, completed) do
    with :ok <- Paths.sync_location(root, target), do: Paths.sync_location(root, source)
  end

  defp advance(root, "replace", source, target, before, before, _completed) do
    Paths.rename(root, source, target)
  end

  defp advance(root, mode, source, target, before, before, _completed)
       when mode in ["move", "mkdir", "park", "publish"] do
    with :ok <- Paths.available(root, target) do
      if mode == "publish",
        do: Paths.publish(root, source, target),
        else: Paths.rename(root, source, target)
    end
  end

  defp advance(_root, _mode, _source, _target, _found, _before, _completed) do
    {:error, :unexpected_filesystem_state}
  end

  defp before_target("replace", before), do: before
  defp before_target(_, _before), do: nil

  defp recover_operation(root, %Operation{state: "pending"} = operation) do
    with {:ok, applied} <- apply_and_commit(root, operation), do: recover_operation(root, applied)
  end

  defp recover_operation(root, %Operation{state: "index_pending"} = operation) do
    with {:ok, committed} <- commit_index(root, operation), do: cleanup(root, committed)
  end

  defp recover_operation(root, %Operation{state: "committed"} = operation),
    do: cleanup(root, operation)

  defp apply_and_commit(root, operation) do
    with {:ok, operation} <- apply_transfers(root, operation) do
      Repo.transact(fn ->
        Enum.each(operation.mutations["entries"], &apply_mutation!/1)
        state = if note_ids(operation) == [], do: "committed", else: "index_pending"
        {:ok, operation |> Ecto.Changeset.change(state: state) |> Repo.update!()}
      end)
    end
  rescue
    error in [
      Exqlite.Error,
      DBConnection.ConnectionError,
      Ecto.ConstraintError,
      Ecto.InvalidChangesetError,
      Ecto.StaleEntryError,
      Ecto.NoResultsError
    ] ->
      {:error, error.__struct__}
  end

  defp commit_index(_root, %Operation{state: "committed"} = operation), do: {:ok, operation}

  defp commit_index(root, %Operation{state: "index_pending"} = operation) do
    Repo.transact(fn ->
      with :ok <- Search.project_notes(root, note_ids(operation)) do
        {:ok, operation |> Ecto.Changeset.change(state: "committed") |> Repo.update!()}
      end
    end)
  rescue
    _error in [
      Exqlite.Error,
      DBConnection.ConnectionError,
      Ecto.ConstraintError,
      Ecto.InvalidChangesetError,
      Ecto.StaleEntryError
    ] ->
      {:error, :search_index_unavailable}
  end

  defp note_ids(operation) do
    for %{"entity" => "note", "id" => id} <- operation.mutations["entries"], uniq: true, do: id
  end

  defp apply_transfers(
         root,
         %Operation{filesystem: %{"transfers" => transfers, "completed" => completed}} = operation
       ) do
    # Persist the cursor before starting another transfer. A later replacement
    # can change the fingerprint of a directory moved by an earlier step.
    result =
      transfers
      |> Enum.with_index(1)
      |> Enum.drop(completed)
      |> Enum.reduce_while({:ok, operation}, fn {step, index}, {:ok, current} ->
        case apply_filesystem(root, %{current | filesystem: step}) do
          :ok ->
            updated =
              current
              |> Ecto.Changeset.change(
                filesystem: Map.put(current.filesystem, "completed", index)
              )
              |> Repo.update!()

            {:cont, {:ok, updated}}

          error ->
            {:halt, error}
        end
      end)

    with {:ok, updated} <- result, :ok <- verify_moved_files(root, transfers), do: {:ok, updated}
  end

  defp apply_transfers(root, operation) do
    with :ok <- apply_filesystem(root, operation), do: {:ok, operation}
  end

  defp verify_moved_files(root, [
         %{"mode" => "move", "source" => source, "target" => target, "after" => fingerprint}
         | rewrites
       ]) do
    # Recover the original move fingerprint in memory only, by accounting for
    # each verified Markdown replacement in the moved file or subtree.
    replacements =
      Map.new(rewrites, fn %{
                             "mode" => "replace",
                             "target" => path,
                             "before" => original,
                             "after" => current
                           } ->
        {Path.join(Path.expand(root), path), {current, original}}
      end)

    with {:ok, nil} <- Paths.fingerprint(root, source),
         {:ok, ^fingerprint} <- Paths.fingerprint(root, target, replacements) do
      :ok
    else
      {:ok, _} -> {:error, :unexpected_filesystem_state}
      error -> error
    end
  end

  defp verify_moved_files(root, transfers) do
    Enum.reduce_while(transfers, :ok, fn step, :ok ->
      expected = step["after"]
      retained = if step["mode"] == "publish", do: expected

      with {:ok, ^expected} <- Paths.fingerprint(root, step["target"]),
           {:ok, ^retained} <- final_source(root, step["source"]) do
        {:cont, :ok}
      else
        _ -> {:halt, {:error, :unexpected_filesystem_state}}
      end
    end)
  end

  defp final_source(root, path) do
    case Paths.fingerprint(root, path) do
      {:error, :enoent} -> {:ok, nil}
      result -> result
    end
  end

  defp apply_mutation!(%{"action" => "attachment_refs", "id" => note_id, "ids" => ids}) do
    Repo.delete_all(from link in NoteAttachment, where: link.note_id == ^note_id)

    rows =
      Repo.all(from item in Attachment, where: item.id in ^ids, select: item.id)
      |> Enum.map(fn id ->
        %{note_id: note_id, attachment_id: id}
      end)

    Repo.insert_all(NoteAttachment, rows)
  end

  defp apply_mutation!(%{"action" => action, "entity" => entity, "id" => id, "attrs" => attrs}) do
    schema = schema(entity)

    case action do
      "insert" ->
        struct!(schema, id: id)
        |> Ecto.Changeset.cast(attrs, Map.fetch!(@fields, schema), empty_values: [])
        |> Repo.insert!()

      "update" ->
        schema
        |> Repo.get!(id)
        |> Ecto.Changeset.cast(attrs, Map.fetch!(@fields, schema), empty_values: [])
        |> Repo.update!()

      "delete" ->
        schema |> Repo.get!(id) |> Repo.delete!()
    end
  end

  defp schema("note"), do: Note
  defp schema("notebook"), do: Notebook
  defp schema("attachment"), do: Attachment
  defp schema("trash"), do: TrashEntry

  defp cleanup(root, operation) do
    transfers = Map.get(operation.filesystem, "transfers", [operation.filesystem])

    with :ok <- remove_artifacts(root, transfers),
         {:ok, _} <- Repo.delete(operation) do
      :ok
    end
  rescue
    error in [Exqlite.Error, DBConnection.ConnectionError, Ecto.StaleEntryError] ->
      {:error, error.__struct__}
  end

  defp remove_artifacts(root, transfers) do
    Enum.reduce_while(transfers, :ok, fn transfer, :ok ->
      result =
        case transfer do
          %{"mode" => "publish", "source" => path, "after" => expected} ->
            Paths.remove_artifact(root, path, expected)

          %{"mode" => "park", "target" => path, "after" => expected} ->
            Paths.remove_artifact(root, path, expected)

          _ ->
            :ok
        end

      if result == :ok, do: {:cont, :ok}, else: {:halt, result}
    end)
  end

  defp log_blocked(operation, reason) do
    Logger.error(
      "Library operation #{operation.id} retained for recovery (#{reason_label(reason)})"
    )
  end

  defp reason_label(reason) when is_atom(reason), do: inspect(reason)
  defp reason_label(_reason), do: "operation error"
end
