defmodule MDNote.SearchTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
  alias Ecto.Adapters.SQL
  alias MDNote.{Library, LibraryFixture, Repo}
  alias MDNote.Library.{Operation, Search.Entry}

  @moduletag :tmp_dir
  setup context, do: LibraryFixture.checkout(context)

  test "finds Chinese substrings and case-insensitive English in titles and entire Markdown bodies" do
    book = notebook("技术")
    title = note(book, "Phoenix 部署手册", "# 配置\n\n服务支持群晖内网。")
    body = note(book, "运维清单", String.duplicate("占位。", 100) <> "中文连续文本、PHOENIX 与进度100%。")
    folded = note(book, "Résumé", "CAFÉ 说明")

    assert ids("phoenix") == [title.id, body.id]
    assert ids("晖") == [title.id]
    assert ids("中文连续") == [body.id]
    assert ids("phoenix 内网") == [title.id]
    assert ids("phoenix 不存在") == []
    assert ids("%") == [body.id]
    assert ids("_") == []
    assert ids(~s(' " = --)) == []
    assert ids("RE\u0301SUME\u0301") == [folded.id]
    assert ids("   ") == []

    {:ok, %{results: [hit]}} = Library.search(%{"q" => "中文连续"})
    assert hit.title == "运维清单"
    assert hit.notebook_path == "notebooks/技术"
    assert hit.updated_at == body.updated_at
  end

  test "updates the projection on save, rename, copy, move and deletion" do
    source = notebook("项目")
    destination = notebook("归档")
    initial = note(source, "旧标题", "原来的检索词")

    assert {:ok, %{revision: 2}} =
             Library.save_note(initial.id, %{"content" => "更换后的 KEYWORD", "base_revision" => 1})

    assert ids("原来的检索词") == []
    assert ids("keyword") == [initial.id]

    assert {:ok, renamed} =
             Library.update_note(initial.id, %{"title" => "新标题", "notebook_id" => destination.id})

    assert ids("旧标题") == []

    assert {:ok, %{results: [%{id: id, notebook_path: "notebooks/归档"}]}} =
             Library.search(%{"q" => "新标题"})

    assert id == renamed.id
    assert {:ok, copy} = Library.copy_note(renamed.id, %{"notebook_id" => source.id})
    assert Enum.sort(ids("keyword")) == Enum.sort([initial.id, copy.id])

    assert :ok = Library.delete_note(renamed.id)
    assert ids("keyword") == [copy.id]
    refute Repo.get(Entry, renamed.id)
  end

  test "backfills old records and rebuilds without adopting external changes", %{root: root} do
    book = notebook("旧库")
    first = note(book, "第一个", "原正文甲")
    second = note(book, "第二个", "原正文乙")

    # The schema migration starts empty when upgrading an existing library.
    Repo.delete_all(Entry)
    assert ids("正文甲") == [first.id]
    assert Repo.aggregate(Entry, :count) == 2

    File.write!(Path.join(root, second.relative_path), "手工改写")
    assert {:ok, %{indexed: 1, skipped: 1}} = Library.rebuild_search()
    assert {:ok, %{results: [], skipped: 1}} = Library.search(%{"q" => "正文乙"})
    assert ids("手工改写") == []
    assert File.read!(Path.join(root, second.relative_path)) == "手工改写"
    assert {:ok, %{content: "原正文甲"}} = Library.get_note(first.id)
  end

  test "keeps original note reads available after an index write failure and retries the journal" do
    book = notebook("索引故障")
    item = note(book, "故障验证", "旧内容")

    SQL.query!(Repo, """
    CREATE TEMP TRIGGER block_search_update BEFORE INSERT ON note_search_entries
    BEGIN SELECT RAISE(ABORT, 'simulated search index failure'); END
    """)

    capture_log(fn ->
      assert {:error, :search_index_unavailable} =
               Library.save_note(item.id, %{"content" => "已经写入的新内容", "base_revision" => 1})

      assert {:ok, %{revision: 2, content: "已经写入的新内容"}} = Library.get_note(item.id)
      assert {:error, :search_index_unavailable} = Library.search(%{"q" => "新内容"})
    end)

    assert [%{state: "index_pending"}] = Repo.all(Operation)
    SQL.query!(Repo, "DROP TRIGGER block_search_update")
    assert ids("新内容") == [item.id]
    assert ids("旧内容") == []
    assert Repo.aggregate(Operation, :count) == 0
  end

  test "paginates a stable result order and validates bounds" do
    book = notebook("分页")

    for index <- 1..51 do
      note(book, "文档 #{index}", "共同关键词")
    end

    assert {:ok, %{results: first, has_more: true}} = Library.search(%{"q" => "共同关键词"})

    assert {:ok, %{results: [last], has_more: false}} =
             Library.search(%{"q" => "共同关键词", "offset" => "50"})

    assert length(first) == 50
    refute Enum.any?(first, &(&1.id == last.id))

    assert {:error, :invalid_search} = Library.search(%{"q" => ["关键词"]})
    assert {:error, :invalid_search} = Library.search(%{"q" => "关键词", "offset" => "-1"})
    assert {:error, :invalid_search} = Library.search(%{"q" => String.duplicate("中", 86)})
  end

  defp ids(query) do
    assert {:ok, %{results: rows}} = Library.search(%{"q" => query})
    Enum.map(rows, & &1.id)
  end

  defp notebook(name) do
    assert {:ok, result} = Library.create_notebook(%{"name" => name})
    result
  end

  defp note(book, title, content) do
    assert {:ok, result} =
             Library.create_note(%{
               "notebook_id" => book.id,
               "title" => title,
               "content" => content
             })

    result
  end
end
