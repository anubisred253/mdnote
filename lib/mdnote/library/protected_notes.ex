defmodule MDNote.Library.ProtectedNotes do
  @moduledoc false
  import Ecto.Query

  alias MDNote.Library
  alias MDNote.Library.{Attachment, AttachmentLinks, Attachments, Journal, Note, NoteAttachment}
  alias MDNote.Library.{NoteCipher, NoteGrants, Operation, Paths, Trash}
  alias MDNote.Repo

  @conversion_limit 128 * 1024 * 1024

  def read(root, %{key_envelope: nil} = note, _access),
    do: Paths.read_note(root, note.relative_path, note.content_hash)

  def read(root, note, access) do
    with {:ok, key} <- NoteGrants.key(note, access), do: read_with_key(root, note, key)
  end

  def unlock(root, %{key_envelope: envelope} = note, password, session)
      when is_binary(envelope) do
    with {:ok, key} <- NoteCipher.unwrap(note.id, envelope, password),
         {:ok, body} <- read_with_key(root, note, key),
         {:ok, token} <- NoteGrants.issue(note, session, key) do
      {:ok, body, token}
    end
  end

  def unlock(_, _, _, _), do: {:error, :note_not_encrypted}

  def enable(root, %{key_envelope: nil} = note, password, confirmation) do
    with :ok <- NoteCipher.password(password),
         true <- password == confirmation,
         {:ok, body} <- read(root, note, nil),
         {:ok, ids} <- AttachmentLinks.references(body, note.relative_path),
         {:ok, assets} <- plain_assets(ids),
         :ok <- conversion_size(assets),
         {:ok, shared} <- shared_assets(root, note, ids) do
      {key, envelope} = NoteCipher.create(note.id, password)

      with {:ok, plans, remaps} <- encrypt_assets(root, assets, note, shared, key),
           {:ok, body} <- AttachmentLinks.replace_assets(body, note.relative_path, remaps),
           {:ok, stored} <- encode_body(note, key, body),
           {:ok, refs} <- AttachmentLinks.references(body, note.relative_path) do
        result = convert(root, note, stored, envelope, "", plans, refs)
        # Remove older plaintext pages from the active WAL when no reader pins it.
        if result == :ok and not Repo.in_transaction?(),
          do: Repo.query("PRAGMA wal_checkpoint(TRUNCATE)")

        result
      end
    else
      false -> {:error, :password_mismatch}
      error -> error
    end
  end

  def enable(_, _, _, _), do: {:error, :note_already_encrypted}

  def disable(root, %{key_envelope: envelope} = note, password) when is_binary(envelope) do
    assets = owned_assets(note.id)

    with :ok <- conversion_size(assets),
         {:ok, key} <- NoteCipher.unwrap(note.id, envelope, password),
         {:ok, body} <- read_with_key(root, note, key),
         {:ok, refs} <- AttachmentLinks.references(body, note.relative_path),
         {:ok, _} <- owned_paths(refs, note.id),
         {:ok, plans} <- decrypt_assets(root, assets, key) do
      convert(root, note, body, nil, Library.contents(body).excerpt, plans, refs)
    end
  end

  def disable(_, _, _), do: {:error, :note_not_encrypted}

  def store_body(note, body, access) do
    with {:ok, refs} <- AttachmentLinks.references(body, note.relative_path) do
      if note.key_envelope do
        with {:ok, key} <- NoteGrants.key(note, access),
             {:ok, paths} <- owned_paths(refs, note.id),
             {:ok, normalized} <- AttachmentLinks.replace_assets(body, note.relative_path, paths),
             {:ok, stored} <- encode_body(note, key, normalized) do
          {:ok, stored, "", refs}
        end
      else
        with :ok <- allow_plain_refs(refs) do
          {:ok, body, Library.contents(body).excerpt, refs}
        end
      end
    end
  end

  def allow_plain_refs(ids) do
    if Repo.exists?(from a in Attachment, where: a.id in ^ids and not is_nil(a.private_note_id)),
      do: {:error, :private_attachment},
      else: :ok
  end

  def owned_assets(id), do: Repo.all(from a in Attachment, where: a.private_note_id == ^id)

  defp plain_assets(ids) do
    assets = Repo.all(from a in Attachment, where: a.id in ^ids and is_nil(a.private_note_id))
    if length(assets) == length(ids), do: {:ok, assets}, else: {:error, :private_attachment}
  end

  defp owned_paths(ids, note) do
    paths =
      Repo.all(
        from a in Attachment,
          where: a.id in ^ids and a.private_note_id == ^note,
          select: {a.id, a.relative_path}
      )

    if length(paths) == length(ids),
      do: {:ok, Map.new(paths)},
      else: {:error, :private_attachment}
  end

  defp read_with_key(root, note, key) do
    with {:ok, stored} <-
           Paths.read_verified(
             root,
             note.relative_path,
             note.content_hash,
             8 * 1024 * 1024 + NoteCipher.overhead()
           ),
         {:ok, plain} <- NoteCipher.open(key, "note:" <> note.id, stored) do
      AttachmentLinks.rebase(plain, NoteCipher.canonical_path(), note.relative_path)
    end
  end

  defp encode_body(note, key, plain) do
    with {:ok, canonical} <-
           AttachmentLinks.rebase(plain, note.relative_path, NoteCipher.canonical_path()) do
      if byte_size(canonical) <= 8 * 1024 * 1024,
        do: {:ok, NoteCipher.seal(key, "note:" <> note.id, canonical)},
        else: {:error, :content_too_large}
    end
  end

  defp conversion_size(assets) do
    if Enum.sum(Enum.map(assets, & &1.size)) <= @conversion_limit,
      do: :ok,
      else: {:error, :transfer_too_large}
  end

  defp shared_assets(_root, _note, []), do: {:ok, MapSet.new()}

  defp shared_assets(root, note, ids) do
    shared =
      Repo.all(
        from link in NoteAttachment,
          where: link.attachment_id in ^ids and link.note_id != ^note.id,
          select: link.attachment_id
      )
      |> MapSet.new()

    pending = MapSet.difference(MapSet.new(ids), shared)

    with {:ok, older} <- legacy_references(root, note, pending),
         unclaimed = MapSet.difference(pending, older),
         {:ok, trashed} <- Trash.referenced_assets(root, MapSet.to_list(unclaimed)) do
      {:ok, shared |> MapSet.union(older) |> MapSet.union(trashed)}
    end
  end

  defp legacy_references(root, note, pending) do
    if MapSet.size(pending) == 0 do
      {:ok, MapSet.new()}
    else
      # Older libraries tracked editor-generated relative links, but not direct API links.
      rows =
        Repo.all(from other in Note, where: other.id != ^note.id and is_nil(other.key_envelope))

      Enum.reduce_while(rows, {:ok, MapSet.new()}, fn other, {:ok, shared} ->
        with {:ok, body} <- Paths.read_note(root, other.relative_path, other.content_hash),
             {:ok, refs} <- AttachmentLinks.references(body, other.relative_path) do
          shared = MapSet.union(shared, MapSet.intersection(pending, MapSet.new(refs)))
          if shared == pending, do: {:halt, {:ok, shared}}, else: {:cont, {:ok, shared}}
        else
          error -> {:halt, error}
        end
      end)
    end
  end

  defp encrypt_assets(root, assets, note, shared, key) do
    Enum.reduce_while(assets, {:ok, [], %{}}, fn asset, {:ok, plans, remaps} ->
      case Attachments.read_stored(root, asset) do
        {:ok, bytes} ->
          if MapSet.member?(shared, asset.id) do
            {id, attrs} = Attachments.prepare(asset.original_name, bytes)
            stored = NoteCipher.seal(key, "asset:" <> id, bytes)
            hash = Paths.digest(stored)

            attrs =
              Map.merge(attrs, %{
                private_note_id: note.id,
                content_hash: hash,
                original_name: Attachments.seal_name(asset.original_name, key, id)
              })

            plan =
              publish(
                attrs.relative_path,
                stored,
                hash,
                Journal.mutation("insert", "attachment", id, attrs)
              )

            {:cont, {:ok, [plan | plans], Map.put(remaps, asset.id, attrs.relative_path)}}
          else
            stored = NoteCipher.seal(key, "asset:" <> asset.id, bytes)
            name = Attachments.seal_name(asset.original_name, key, asset.id)

            {:cont,
             {:ok, [asset_replace(asset, stored, note.id, name) | plans],
              Map.put(remaps, asset.id, asset.relative_path)}}
          end

        error ->
          {:halt, error}
      end
    end)
  end

  defp decrypt_assets(root, assets, key) do
    Enum.reduce_while(assets, {:ok, []}, fn asset, {:ok, plans} ->
      with {:ok, stored} <- Attachments.read_stored(root, asset),
           {:ok, plain} <- NoteCipher.open(key, "asset:" <> asset.id, stored),
           {:ok, name} <- Attachments.open_name(asset, key) do
        {:cont, {:ok, [asset_replace(asset, plain, nil, name) | plans]}}
      else
        error -> {:halt, error}
      end
    end)
  end

  defp asset_replace(asset, bytes, owner, name) do
    hash = Paths.digest(bytes)

    mutation =
      Journal.mutation("update", "attachment", asset.id, %{
        content_hash: hash,
        private_note_id: owner,
        original_name: name
      })

    replace(asset.relative_path, bytes, asset.content_hash, hash, mutation)
  end

  defp convert(root, note, bytes, envelope, excerpt, assets, refs) do
    hash = Paths.digest(bytes)

    attrs = %{
      content_hash: hash,
      key_envelope: envelope,
      excerpt: excerpt,
      revision: note.revision + 1
    }

    body =
      replace(
        note.relative_path,
        bytes,
        note.content_hash,
        hash,
        Journal.mutation("update", "note", note.id, attrs)
      )

    operation = Ecto.UUID.generate()
    plans = [body | assets]

    result =
      with :ok <- stage(root, plans),
           steps = Enum.map(plans, &elem(&1, 0)),
           mutations = Enum.map(plans, &elem(&1, 2)) ++ [Journal.attachment_refs(note.id, refs)],
           :ok <- Journal.run(root, operation, Journal.steps(steps), mutations) do
        NoteGrants.revoke_note(note.id)
      end

    if match?({:error, _}, result) and is_nil(Repo.get(Operation, operation)) do
      for {%{"source" => source, "after" => fingerprint}, _, _} <- plans,
          do: Paths.remove_artifact(root, source, fingerprint)
    end

    result
  end

  defp replace(path, bytes, before, after_hash, mutation) do
    source = Paths.stage(Ecto.UUID.generate())

    step =
      Journal.transfer(
        "replace",
        source,
        path,
        Paths.file_fingerprint(before),
        Paths.file_fingerprint(after_hash)
      )

    {step, bytes, mutation}
  end

  defp publish(path, bytes, hash, mutation) do
    source = Paths.stage(Ecto.UUID.generate())

    {Journal.transfer("publish", source, path, nil, Paths.file_fingerprint(hash)), bytes,
     mutation}
  end

  defp stage(root, plans) do
    Enum.reduce_while(plans, :ok, fn {step, bytes, _}, :ok ->
      with :ok <- check_target(root, step),
           :ok <- Paths.write_stage(root, step["source"], bytes) do
        {:cont, :ok}
      else
        error -> {:halt, error}
      end
    end)
  end

  defp check_target(root, %{"mode" => "publish", "target" => target}),
    do: Paths.available(root, target)

  defp check_target(_, _), do: :ok
end
