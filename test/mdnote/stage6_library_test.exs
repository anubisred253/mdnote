defmodule MDNote.Stage6LibraryTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
  alias Ecto.Adapters.SQL
  alias MDNote.{Library, LibraryFixture, Repo}
  alias MDNote.Library.{Attachment, Attachments, Note, NoteAttachment, Notebook, Operation, Paths}
  alias MDNote.Library.ProtectedNotes

  @moduletag :tmp_dir
  setup context, do: LibraryFixture.checkout(context)

  test "favorites ignore trashed notes and restoration preserves identity and rejects stale drafts",
       %{root: root} do
    book = book("原位置")
    note = note(book, "同名", "回收站检索文本")
    assert {:ok, %{favorite: true, revision: 1}} = Library.favorite(note.id, true)
    assert {:ok, [%{id: id}]} = Library.list_notes(%{"view" => "favorites"})
    assert id == note.id
    assert :ok = Library.delete_note(note.id)
    refute File.exists?(Path.join(root, note.relative_path))
    assert {:ok, []} = Library.list_notes(%{"view" => "favorites"})
    assert {:ok, %{results: []}} = Library.search(%{"q" => "回收站检索"})
    assert {:error, :not_found} = Library.get_note(note.id)
    assert {:ok, [entry]} = Library.list_trash()
    assert File.read!(Path.join(root, Paths.trash(entry.id))) == "回收站检索文本"
    occupied = note(book, "同名", "保留这个文件")
    assert {:error, :name_conflict} = Library.restore_trash(entry.id, %{})
    assert {:ok, %{content: "保留这个文件"}} = Library.get_note(occupied.id)
    assert :ok = Library.restore_trash(entry.id, %{"name" => "已恢复"})

    assert {:ok, %{title: "已恢复", favorite: true, revision: 2, inserted_at: original}} =
             Library.get_note(note.id)

    assert original == note.inserted_at

    assert {:error, {:revision_conflict, 2}} =
             Library.save_note(note.id, %{"base_revision" => 1, "content" => "过期内容"})

    assert {:ok, %{results: [%{id: ^id, favorite: true}]}} = Library.search(%{"q" => "回收站检索"})
    assert {:ok, []} = Library.list_trash()
  end

  test "restores a notebook subtree deeper in the library and purges it without removing shared attachments",
       %{root: root} do
    parent = book("新位置")
    top = book("旧位置")
    child = book("章节", top.id)
    png = File.read!("priv/stage0/sample.png")
    assert {:ok, asset} = Attachments.upload(upload(root, "picture.png", png))
    original = note(child, "图示", "![图](../../../#{asset.relative_path})")
    shared = note(parent, "共享", "![图](../../#{asset.relative_path})")
    summary = note(top, "概览", "与子目录并列的文件")
    details = note(child, "说明", "与图示并列的文件")
    external = Path.join(root, top.relative_path <> "/外部.txt")
    File.write!(external, "保留外部文件")
    assert {:error, :external_change} = Library.delete_notebook(top.id, true)
    assert File.read!(external) == "保留外部文件"
    File.rm!(external)

    assert :ok = Library.delete_notebook(top.id, true)
    assert {:ok, [%{kind: "notebook", notes_count: 3} = trashed]} = Library.list_trash()
    refute Repo.get(Note, original.id)
    assert :ok = Library.restore_trash(trashed.id, %{"parent_id" => parent.id})
    assert Repo.get!(Notebook, top.id).parent_id == parent.id
    assert Repo.get!(Notebook, child.id).parent_id == top.id
    assert {:ok, %{content: content, revision: 2}} = Library.get_note(original.id)
    assert content == "![图](../../../../#{asset.relative_path})"
    assert {:ok, %{content: "与子目录并列的文件"}} = Library.get_note(summary.id)
    assert {:ok, %{content: "与图示并列的文件"}} = Library.get_note(details.id)
    assert Repo.get_by!(NoteAttachment, note_id: original.id).attachment_id == asset.id

    assert :ok = Library.delete_notebook(top.id, true)
    assert {:ok, [entry]} = Library.list_trash()
    assert :ok = Library.purge_trash(entry.id)
    refute File.exists?(Path.join(root, Paths.trash(entry.id)))
    assert {:error, :not_found} = Library.restore_trash(entry.id, %{})
    assert {:ok, %{content: _}} = Library.get_note(shared.id)
    assert {:ok, %Attachment{}, ^png} = Attachments.get(asset.id)
    assert File.ls!(Path.join(root, "runtime/journal")) == []
  end

  test "restores a separately deleted note after its original notebook has been purged", %{
    root: root
  } do
    from = book("后来删除")
    to = book("有效目录")
    item = note(from, "独立回收", "内容")
    assert :ok = Library.delete_note(item.id)
    assert :ok = Library.delete_notebook(from.id)
    assert {:ok, entries} = Library.list_trash()
    folder_entry = Enum.find(entries, &(&1.kind == "notebook"))
    note_entry = Enum.find(entries, &(&1.kind == "note"))
    assert :ok = Library.purge_trash(folder_entry.id)
    assert {:error, :restore_destination_required} = Library.restore_trash(note_entry.id, %{})
    assert File.exists?(Path.join(root, Paths.trash(note_entry.id)))
    assert :ok = Library.restore_trash(note_entry.id, %{"parent_id" => to.id})
    assert Repo.get!(Note, item.id).notebook_id == to.id
  end

  test "checks every trash entry before emptying and preserves live notes and shared attachments",
       %{
         root: root
       } do
    active = book("保留笔记本")
    removed = book("待清空笔记本")
    png = File.read!("priv/stage0/sample.png")
    assert {:ok, asset} = Attachments.upload(upload(root, "shared.png", png))
    kept = note(active, "保留笔记", "![图](../../#{asset.relative_path})")
    single = note(active, "单独清空", "待清空内容")
    child = note(removed, "目录内清空", "![图](../../#{asset.relative_path})")

    assert {:ok, %{encrypted: true}} =
             Library.enable_encryption(child.id, %{
               "base_revision" => child.revision,
               "password" => "trash-test",
               "confirmation" => "trash-test"
             })

    assert [private_asset] = ProtectedNotes.owned_assets(child.id)
    assert :ok = Library.delete_note(single.id)
    assert :ok = Library.delete_notebook(removed.id, true)
    assert {:ok, entries} = Library.list_trash()
    assert length(entries) == 2

    single_entry = Enum.find(entries, &(&1.kind == "note"))
    file = Path.join(root, Paths.trash(single_entry.id))
    original = File.read!(file)
    File.write!(file, "外部修改")

    assert {:error, :external_change} = Library.empty_trash()
    assert {:ok, ^entries} = Library.list_trash()
    assert Enum.all?(entries, &File.exists?(Path.join(root, Paths.trash(&1.id))))
    assert Repo.all(Operation) == []

    File.write!(file, original)
    assert :ok = Library.empty_trash()
    assert :ok = Library.empty_trash()
    assert {:ok, []} = Library.list_trash()
    refute Enum.any?(entries, &File.exists?(Path.join(root, Paths.trash(&1.id))))
    assert {:error, :not_found} = Library.get_note(child.id)
    refute Repo.get(Attachment, private_asset.id)
    refute File.exists?(Path.join(root, private_asset.relative_path))
    assert {:ok, %{content: _}} = Library.get_note(kept.id)
    assert {:ok, %Attachment{}, ^png} = Attachments.get(asset.id)
    assert Repo.all(Operation) == []
  end

  test "imports UTF-8 Markdown and portable attachments and exports a reimportable ZIP", %{
    root: root
  } do
    png = File.read!("priv/stage0/sample.png")

    body =
      "# 标题\n\n![正图](<../资源/图 一.png>)\n\n[文字][图]\n\n[图]: ../资源/图%20一.png\n\n~~~text\n../资源/图 一.png\n~~~\n"

    plain = <<239, 187, 191>> <> "# 保留原文\r\n\r\n正文\r\n"
    entries = [{"下级/正文.MD", body}, {"资源/图 一.png", png}, {"普通.md", plain}]

    assert {:ok, %{notes: 2, attachments: 1, notebook_id: imported}} =
             import_at(root, "整批导入", entries)

    [md, simple] = Enum.sort_by(Repo.all(Note), & &1.relative_path)
    assert simple.title == "普通"
    assert {:ok, %{content: ^plain}} = Library.get_note(simple.id)

    assert {:ok, {"普通.md", "text/markdown", ^plain}} =
             Library.export_markdown(%{"note_id" => simple.id})

    assert [attachment] = Repo.all(Attachment)
    assert {:ok, %{content: retargeted}} = Library.get_note(md.id)
    assert retargeted =~ "![正图](<../../../#{attachment.relative_path}>)"
    assert retargeted =~ "[图]: ../../../#{attachment.relative_path}"
    assert retargeted =~ "~~~text\n../资源/图 一.png\n~~~"

    assert {:ok, {"整批导入.zip", "application/zip", archive}} =
             Library.export_markdown(%{"notebook_id" => imported})

    assert {:ok, archived} = :zip.extract(archive, [:memory])

    portable =
      for {path, bytes} <- archived, List.last(path) != ?/, do: {List.to_string(path), bytes}

    assert {attachment.relative_path, png} in portable
    assert {"notebooks/整批导入/下级/正文.md", retargeted} in portable
    assert {:ok, %{notes: 2, attachments: 1}} = import_at(root, "还原 ZIP", portable)

    restored =
      Enum.find(
        Repo.all(Note),
        &(String.starts_with?(&1.relative_path, "notebooks/还原 ZIP/") and &1.title == "正文")
      )

    assert {:ok, %{content: imported_body}} = Library.get_note(restored.id)
    link = Repo.get_by!(NoteAttachment, note_id: restored.id)
    assert link.attachment_id != attachment.id
    assert {:ok, %Attachment{relative_path: path}, ^png} = Attachments.get(link.attachment_id)
    assert imported_body =~ path
  end

  test "rejects an invalid import before publishing any files and recovers a failed metadata transaction",
       %{root: root} do
    assert {:error, :invalid_import_path} = import_at(root, "路径", [{"../outside.md", "isolated"}])
    assert {:error, :invalid_import_encoding} = import_at(root, "编码", [{"坏.md", <<255>>}])
    assert {:error, :name_conflict} = import_at(root, "重名", [{"目录/a.md", "a"}, {"目录/A.MD", "b"}])
    assert {:error, :name_conflict} = import_at(root, "目录重名", [{"A/a.md", "a"}, {"a/b.md", "b"}])
    assert {:ok, []} = Library.list_notebooks()
    assert File.ls!(Path.join(root, "runtime/journal")) == []

    SQL.query!(Repo, """
    CREATE TEMP TRIGGER fail_import BEFORE INSERT ON notes
    BEGIN SELECT RAISE(ABORT, 'simulated import failure'); END
    """)

    capture_log(fn ->
      assert {:error, :storage_unavailable} =
               import_at(root, "事务", [{"子/恢复.md", "可恢复"}, {"子/a.txt", "attachment"}])

      assert {:error, :recovery_required} = Library.list_notebooks()
    end)

    assert Repo.aggregate(Note, :count) == 0
    assert [%{state: "pending"}] = Repo.all(Operation)
    SQL.query!(Repo, "DROP TRIGGER fail_import")
    assert {:ok, [%{name: "事务", children: [%{name: "子"}]}]} = Library.list_notebooks()
    assert {:ok, %{results: [%{title: "恢复"}]}} = Library.search(%{"q" => "可恢复"})
    assert Repo.aggregate(Attachment, :count) == 1
    assert Repo.aggregate(Operation, :count) == 0
    assert File.ls!(Path.join(root, "runtime/journal")) == []
  end

  defp book(name, parent \\ nil) do
    {:ok, book} = Library.create_notebook(%{"name" => name, "parent_id" => parent})
    book
  end

  defp note(book, title, body) do
    {:ok, note} =
      Library.create_note(%{"notebook_id" => book.id, "title" => title, "content" => body})

    note
  end

  defp import_at(root, name, entries) do
    paths = Enum.map(entries, &elem(&1, 0))
    files = for {path, data} <- entries, do: upload(root, Path.basename(path), data)
    Library.import_markdown(%{"name" => name, "paths" => Jason.encode!(paths), "files" => files})
  end

  defp upload(root, filename, contents) do
    path = Path.join(root, "incoming-" <> Ecto.UUID.generate())
    File.write!(path, contents)
    %Plug.Upload{path: path, filename: filename, content_type: "application/octet-stream"}
  end
end
