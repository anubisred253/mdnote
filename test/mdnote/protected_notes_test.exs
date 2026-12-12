defmodule MDNote.ProtectedNotesTest do
  use ExUnit.Case

  alias MDNote.{Library, LibraryFixture}
  alias MDNote.Library.Attachments

  @moduletag :tmp_dir
  @password "r73T!w"
  @secret "private marker only in diary body"
  @attachment_bytes "the confidential attachment bytes"

  setup context do
    %{root: root} = LibraryFixture.checkout(context)
    {:ok, book} = Library.create_notebook(%{"name" => "Diaries"})
    path = Path.join(root, "input.txt")
    File.mkdir_p!(root)
    File.write!(path, @attachment_bytes)
    {:ok, asset} = Attachments.upload(%Plug.Upload{path: path, filename: "input.txt"})
    File.rm!(path)
    body = @secret <> "\n\n[File](../../" <> asset.relative_path <> ")"

    {:ok, note} =
      Library.create_note(%{
        "title" => "Locked diary",
        "notebook_id" => book.id,
        "content" => body
      })

    %{root: root, note: note, book: book, asset: asset, body: body}
  end

  test "persists ciphertext, binds unlocking to a session and excludes full text after rebuilding",
       %{note: note, asset: asset, root: root, body: body} do
    assert {:error, :invalid_note_password} =
             Library.enable_encryption(note.id, %{
               "base_revision" => note.revision,
               "password" => "纸舟穿过晨",
               "confirmation" => "纸舟穿过晨"
             })

    assert {:error, :password_mismatch} =
             Library.enable_encryption(note.id, %{
               "base_revision" => note.revision,
               "password" => @password,
               "confirmation" => @password <> "!"
             })

    assert {:ok, %{encrypted: true, excerpt: ""} = encrypted} = encrypt(note)
    refute File.read!(Path.join(root, note.relative_path)) =~ @secret
    refute File.read!(Path.join(root, asset.relative_path)) =~ @attachment_bytes
    assert {:error, :not_found} = Attachments.get(asset.id)
    assert {:ok, locked} = Library.get_note(note.id)
    refute Map.has_key?(locked, :content)
    refute Map.has_key?(locked, :key_envelope)

    assert {:error, :wrong_note_password} =
             Library.unlock_note(note.id, "wrong diary passphrase", "first session")

    assert {:ok, %{note: %{content: ^body}, unlock: unlock}} =
             Library.unlock_note(note.id, @password, "first session")

    assert {:error, :note_locked} =
             Library.export_markdown(%{"note_id" => note.id}, {"another session", unlock})

    assert {:ok, {_, "application/zip", archive}} =
             Library.export_markdown(%{"note_id" => note.id}, {"first session", unlock})

    assert {:ok, contents} = :zip.extract(archive, [:memory])
    assert {String.to_charlist(note.relative_path), body} in contents
    assert {String.to_charlist(asset.relative_path), @attachment_bytes} in contents

    assert {:ok, {_, "application/zip", bulk, 1}} = Library.export_markdown(%{})
    assert {:ok, files} = :zip.extract(bulk, [:memory])
    refute Enum.any?(files, fn {_, bytes} -> bytes =~ @secret or bytes =~ @attachment_bytes end)
    assert {:ok, _} = Library.rebuild_search()
    assert {:ok, %{results: []}} = Library.search(%{"q" => @secret})

    assert {:ok, %{results: [%{id: id, encrypted: true, excerpt: ""}]}} =
             Library.search(%{"q" => "locked diary"})

    assert id == note.id

    assert {:ok, %{content: ^body, encrypted: false}} =
             Library.disable_encryption(note.id, %{
               "base_revision" => encrypted.revision,
               "password" => @password
             })

    assert {:ok, _, @attachment_bytes} = Attachments.get(asset.id)
    assert {:ok, %{results: [%{id: ^id}]}} = Library.search(%{"q" => @secret})
  end

  test "separates a shared attachment and preserves encryption across a move and trash restore",
       %{note: note, asset: asset, book: book, body: body, root: root} do
    assert {:ok, public} =
             Library.create_note(%{
               "title" => "Public copy",
               "notebook_id" => book.id,
               "content" => body
             })

    assert :ok = Library.delete_note(public.id)
    assert {:ok, _} = encrypt(note)
    assert {:ok, _, @attachment_bytes} = Attachments.get(asset.id)
    {:ok, deeper} = Library.create_notebook(%{"name" => "Deep", "parent_id" => book.id})
    assert {:ok, _} = Library.update_note(note.id, %{"notebook_id" => deeper.id})

    assert {:ok, %{note: %{content: moved}, unlock: token}} =
             Library.unlock_note(note.id, @password, "test session")

    refute moved =~ asset.relative_path
    assert [_, filename] = Regex.run(~r{\.\./\.\./\.\./attachments/([^\)]+)}, moved)

    assert {:ok, _, @attachment_bytes} =
             Attachments.get_private(filename, {"test session", token})

    assert :ok = Library.delete_note(note.id)
    assert {:error, :not_found} = Attachments.get_private(filename, {"test session", token})
    assert {:ok, trash} = Library.list_trash()
    private = Enum.find(trash, &(&1.name == "Locked diary"))
    public = Enum.find(trash, &(&1.name == "Public copy"))
    assert :ok = Library.restore_trash(private.id, %{"parent_id" => book.id})
    assert :ok = Library.restore_trash(public.id, %{})
    assert {:ok, %{encrypted: true}} = Library.get_note(note.id)

    assert {:ok, %{note: %{content: restored}}} =
             Library.unlock_note(note.id, @password, "test session")

    assert restored =~ "../../attachments/" <> filename
    assert {:error, :not_found} = Attachments.get_asset(filename)
    refute File.read!(Path.join([root, "attachments", filename])) =~ @attachment_bytes
  end

  defp encrypt(note) do
    Library.enable_encryption(note.id, %{
      "base_revision" => note.revision,
      "password" => @password,
      "confirmation" => @password
    })
  end
end
