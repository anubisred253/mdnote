defmodule MDNote.AttachmentsTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
  alias Ecto.Adapters.SQL
  alias MDNote.{Library, LibraryFixture, Repo}
  alias MDNote.Library.{Attachment, Attachments, Note, NoteAttachment, Operation}

  @moduletag :tmp_dir
  setup context, do: LibraryFixture.checkout(context)

  test "shares attachment bytes across copies and rebases links on a note and an entire subtree move",
       %{root: root} do
    %{id: asset_id, relative_path: asset} = attachment(root)
    source = book("来源")
    folder = book("子目录")
    archive = book("归档")

    {:ok, note} =
      Library.create_note(%{
        "title" => "示例",
        "notebook_id" => source.id,
        "content" => "![本地](../../#{asset})\n\n~~~text\n../../#{asset}\n~~~\n"
      })

    assert Repo.get_by!(NoteAttachment, note_id: note.id).attachment_id == asset_id

    {:ok, folder} = Library.update_notebook(folder.id, %{"parent_id" => archive.id})
    {:ok, moved} = Library.update_note(note.id, %{"notebook_id" => folder.id})
    assert moved.revision == 2

    assert File.read!(Path.join(root, moved.relative_path)) ==
             "![本地](../../../#{asset})\n\n~~~text\n../../#{asset}\n~~~\n"

    {:ok, copy} = Library.copy_note(note.id, %{"notebook_id" => source.id})
    {:ok, copied} = Library.get_note(copy.id)
    assert copied.content =~ "![本地](../../#{asset})"
    assert Repo.aggregate(NoteAttachment, :count) == 2

    {:ok, _} = Library.update_notebook(folder.id, %{"parent_id" => nil})
    {:ok, reread} = Library.get_note(note.id)
    assert reread.revision == 3
    assert reread.content == copied.content
    assert :ok = Library.delete_note(note.id)
    assert Repo.aggregate(NoteAttachment, :count) == 1
    assert File.regular?(Path.join(root, asset))
    assert {:ok, %Attachment{id: ^asset_id}, _bytes} = Attachments.get(asset_id)
  end

  test "recovers a moved and rewritten note once after metadata commit failure", %{root: root} do
    %{relative_path: asset} = attachment(root)
    source = book("原目录")
    parent = book("目的地")
    {:ok, nested} = Library.create_notebook(%{"name" => "下一级", "parent_id" => parent.id})

    {:ok, note} =
      Library.create_note(%{
        "title" => "移动恢复",
        "notebook_id" => source.id,
        "content" => "[附件](../../#{asset})"
      })

    SQL.query!(Repo, """
    CREATE TEMP TRIGGER fail_moved_note BEFORE UPDATE ON notes
    BEGIN SELECT RAISE(ABORT, 'simulated move failure'); END
    """)

    capture_log(fn ->
      assert {:error, :storage_unavailable} =
               Library.update_note(note.id, %{"notebook_id" => nested.id})
    end)

    assert Repo.get!(Note, note.id).relative_path == note.relative_path
    assert [%{filesystem: %{"completed" => 2}, state: "pending"}] = Repo.all(Operation)
    refute File.exists?(Path.join(root, note.relative_path))

    target = Path.join(root, "notebooks/目的地/下一级/移动恢复.md")
    assert File.read!(target) == "[附件](../../../#{asset})"
    SQL.query!(Repo, "DROP TRIGGER fail_moved_note")
    File.write!(target, "外部修改")
    capture_log(fn -> assert {:error, :recovery_required} = Library.get_note(note.id) end)
    assert File.read!(target) == "外部修改"
    assert Repo.get!(Note, note.id).revision == 1
    File.write!(target, "[附件](../../../#{asset})")

    assert {:ok, %{revision: 2, content: body}} = Library.get_note(note.id)
    assert body == "[附件](../../../#{asset})"
    assert {:ok, %{revision: 2}} = Library.get_note(note.id)
    assert Repo.aggregate(Operation, :count) == 0
  end

  defp attachment(root) do
    local = Path.join(root, "示例.png")
    bytes = File.read!(Application.app_dir(:mdnote, "priv/stage0/sample.png"))
    File.write!(local, bytes)

    assert {:ok, attached} =
             Attachments.upload(%Plug.Upload{
               path: local,
               filename: "示例.png",
               content_type: "text/plain"
             })

    assert attached.mime_type == "image/png"
    assert attached.image
    assert File.read!(Path.join(root, attached.relative_path)) == bytes
    attached
  end

  defp book(name) do
    {:ok, result} = Library.create_notebook(%{"name" => name})
    result
  end
end
