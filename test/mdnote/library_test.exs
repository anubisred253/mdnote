defmodule MDNote.LibraryTest do
  use ExUnit.Case

  alias MDNote.Library
  alias MDNote.LibraryFixture
  alias MDNote.Repo
  alias MDNote.Library.{Note, Operation, Paths}

  @moduletag :tmp_dir
  setup context, do: LibraryFixture.checkout(context)

  test "creates, lists, renames and moves a real three-level notebook tree", %{root: root} do
    a = notebook("工作")
    b = notebook("技术", a.id)
    c = notebook("笔记", b.id)
    archive = notebook("归档")
    note = note(c.id, "群晖部署", "# 中文正文\n")
    assert File.read!(Path.join(root, note.relative_path)) == "# 中文正文\n"

    assert {:error, :notebook_cycle} = Library.update_notebook(a.id, %{"parent_id" => c.id})
    assert {:error, :notebook_not_empty} = Library.delete_notebook(a.id)
    assert {:error, :notebook_not_empty} = Library.delete_notebook(c.id)

    assert {:ok, moved} =
             Library.update_notebook(b.id, %{"parent_id" => archive.id, "name" => "技术资料"})

    assert moved.id == b.id
    assert moved.relative_path == "notebooks/归档/技术资料"
    refute File.exists?(Path.join(root, "notebooks/工作/技术"))
    assert {:ok, fetched} = Library.get_note(note.id)
    assert fetched.relative_path == "notebooks/归档/技术资料/笔记/群晖部署.md"
    assert fetched.content == "# 中文正文\n"
    assert fetched.revision == note.revision + 1
    assert File.read!(Path.join(root, fetched.relative_path)) == fetched.content

    assert {:ok, tree} = Library.list_notebooks()
    destination = Enum.find(tree, &(&1.id == archive.id))
    assert destination.note_count == 0

    assert [%{id: b_id, note_count: 0, children: [%{id: c_id, note_count: 1, children: []}]}] =
             destination.children

    assert {b_id, c_id} == {b.id, c.id}
    assert :ok = Library.delete_notebook(a.id)
    refute File.exists?(Path.join(root, a.relative_path))
  end

  test "creates, duplicates with distinct IDs, moves and deletes notes", %{root: root} do
    origin = notebook("来源")
    target = notebook("目标")
    source = note(origin.id, "示例", "UTF-8 示例\n")
    blank = note(origin.id, "空白", "")
    assert blank.excerpt == ""
    assert source.revision == 1
    assert {:ok, first_copy} = Library.copy_note(source.id, %{})
    assert {:ok, second_copy} = Library.copy_note(source.id, %{})
    assert first_copy.title == "示例 (副本)"
    assert second_copy.title == "示例 (副本 2)"
    assert first_copy.id != source.id
    assert second_copy.id != first_copy.id

    assert {:ok, []} =
             Library.list_notes(%{"notebook_id" => target.id})

    assert {:ok, renamed} =
             Library.update_note(first_copy.id, %{"notebook_id" => target.id, "title" => "改名"})

    assert renamed.id == first_copy.id
    assert renamed.relative_path == "notebooks/目标/改名.md"
    assert renamed.revision == 2
    assert File.read!(Path.join(root, renamed.relative_path)) == "UTF-8 示例\n"
    refute File.exists?(Path.join(root, first_copy.relative_path))

    assert {:ok, [%{id: copy_id}]} = Library.list_notes(%{"notebook_id" => target.id})
    assert copy_id == first_copy.id
    assert :ok = Library.delete_note(renamed.id)
    assert {:error, :not_found} = Library.get_note(renamed.id)
    refute File.exists?(Path.join(root, renamed.relative_path))
    assert File.read!(Path.join(root, source.relative_path)) == "UTF-8 示例\n"
    assert :ok = Library.delete_notebook(target.id)
    assert {:ok, recent} = Library.list_notes(%{"view" => "recent", "sort" => "title"})

    assert Enum.map(recent, & &1.title) ==
             Enum.sort([source.title, blank.title, second_copy.title])

    assert {:error, :invalid_view} =
             Library.list_notes(%{"view" => "recent", "notebook_id" => origin.id})

    assert Repo.aggregate(Operation, :count) == 0
  end

  test "protects revisions across concurrent clients", %{root: root} do
    b = notebook("并发")
    record = note(b.id, "并发编辑", "初始")

    assert {:ok, %{revision: 1}} =
             Library.save_note(record.id, %{"content" => "初始", "base_revision" => 1})

    writes =
      for body <- ["第一个版本\n", "第二个版本\n"] do
        Task.async(fn ->
          {body, Library.save_note(record.id, %{"content" => body, "base_revision" => 1})}
        end)
      end
      |> Enum.map(&Task.await(&1, 10_000))

    assert [{winner, {:ok, %{revision: 2}}}] =
             Enum.filter(writes, fn {_, result} -> match?({:ok, _}, result) end)

    assert [{_, {:error, {:revision_conflict, 2}}}] =
             Enum.filter(writes, fn {_, result} -> match?({:error, _}, result) end)

    assert {:ok, %{content: ^winner, revision: 2}} = Library.get_note(record.id)
    assert File.read!(Path.join(root, record.relative_path)) == winner
    assert Repo.get!(Note, record.id).content_hash == Paths.digest(winner)
  end

  test "rejects path names and case collisions without clobbering a file", %{root: root} do
    for name <- ["", "..", "../outside", "C:\\outside", "name.", "CON", "COM¹.md", "foo\u0000bar"] do
      assert {:error, :invalid_name} = Library.create_notebook(%{"name" => name})
    end

    b = notebook("Collection")
    assert {:error, :name_conflict} = Library.create_notebook(%{"name" => "collection"})
    first = note(b.id, "Draft", "保留")

    assert {:error, :name_conflict} =
             Library.create_note(%{"title" => "draft", "notebook_id" => b.id, "content" => "覆盖"})

    assert {:error, :name_conflict} =
             Library.create_notebook(%{"name" => "Draft.md", "parent_id" => b.id})

    assert File.read!(Path.join(root, first.relative_path)) == "保留"
    assert {:error, :not_found} = Library.get_note("../outside")
    assert {:error, :unsafe_path} = Paths.resolve(root, "notebooks/../../outside.md")
    assert {:error, :unsafe_path} = Paths.resolve(root, "D:/outside.md")
  end

  test "preserves external edits and unregistered files", %{root: root} do
    b = notebook("已有文件")
    record = note(b.id, "正文", "旧正文")
    absolute = Path.join(root, record.relative_path)
    File.write!(absolute, "手工编辑")
    assert {:error, :external_change} = Library.get_note(record.id)

    assert {:error, :external_change} =
             Library.save_note(record.id, %{"content" => "不能覆盖", "base_revision" => 1})

    assert {:error, :external_change} = Library.update_note(record.id, %{"title" => "新名"})
    assert {:error, :external_change} = Library.delete_note(record.id)
    assert File.read!(absolute) == "手工编辑"
    assert Repo.get!(Note, record.id).revision == 1

    empty = notebook("外部未登记")
    untracked = Path.join([root, empty.relative_path, "未知.md"])
    File.write!(untracked, "不能删除")
    assert {:error, :notebook_not_empty} = Library.delete_notebook(empty.id)
    assert File.read!(untracked) == "不能删除"
    assert Repo.aggregate(Operation, :count) == 0
  end

  test "stages files exclusively and rejects a non-directory journal layout", %{root: root} do
    b = notebook("写入失败")
    record = note(b.id, "原始", "原始内容")
    stage = Paths.stage(Ecto.UUID.generate())
    assert :ok = Paths.write_stage(root, stage, "独立暂存")
    assert {:error, :eexist} = Paths.write_stage(root, stage, "不能覆盖")
    assert File.read!(Path.join(root, stage)) == "独立暂存"

    source = Path.join(root, "runtime/journal")
    File.rename!(source, Path.join(root, "runtime/original-journal"))
    File.write!(source, "阻断路径")

    assert {:error, :unsafe_path} =
             Library.save_note(record.id, %{"content" => "不能提交", "base_revision" => 1})

    assert Repo.get!(Note, record.id).revision == 1
    assert File.read!(Path.join(root, record.relative_path)) == "原始内容"
    assert Repo.aggregate(Operation, :count) == 0
  end

  defp notebook(name, parent_id \\ nil) do
    assert {:ok, notebook} = Library.create_notebook(%{"name" => name, "parent_id" => parent_id})
    notebook
  end

  defp note(notebook_id, title, content) do
    assert {:ok, note} =
             Library.create_note(%{
               "title" => title,
               "notebook_id" => notebook_id,
               "content" => content
             })

    note
  end
end
