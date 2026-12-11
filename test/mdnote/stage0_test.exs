defmodule MDNote.Stage0Test do
  use ExUnit.Case

  alias Ecto.Adapters.SQL
  alias MDNote.{Repo, Stage0}

  setup do
    :ok = SQL.Sandbox.checkout(Repo)
    Stage0.seed!()
    :ok
  end

  test "searches Chinese substrings, ASCII words and mixed text in SQLite" do
    for term <- ["研", "研发", "研发手册", "pHOENIX", "全文", "NAS内网", "nas内网", "%"] do
      assert Enum.any?(Stage0.search(term), &(&1.id == "search")), term
    end

    assert [%{id: "search"} | _] = Stage0.search("Phoenix")
    assert [%{id: "roundtrip"} | _] = Stage0.search("连续中文")
  end

  test "empty, missing and SQL syntax-like input produces no matches" do
    for term <- ["", "  ", "不存在的关键词", "_%", "' OR 1=1 --"] do
      assert Stage0.search(term) == [], term
    end
  end

  test "compares Unicode61 and trigram MATCH on the bundled SQLite engine" do
    version = query!("SELECT sqlite_version()").rows
    query!("CREATE VIRTUAL TABLE temp.stage0_unicode_probe USING fts5(content)")

    query!(
      "CREATE VIRTUAL TABLE temp.stage0_trigram_probe USING fts5(content, tokenize='trigram')"
    )

    for table <- ["stage0_unicode_probe", "stage0_trigram_probe"] do
      query!("INSERT INTO #{table} (content) VALUES (?)", ["群晖云笔记 Phoenix"])
    end

    assert match_count("stage0_unicode_probe", "云笔记") == 0
    assert match_count("stage0_unicode_probe", "phoenix") == 1
    assert match_count("stage0_trigram_probe", "云笔记") == 1
    assert match_count("stage0_trigram_probe", "群晖") == 0

    IO.puts(
      "Stage 0 SQLite #{inspect(version)}: unicode61 inner substring missed; trigram needs 3 characters"
    )
  end

  defp match_count(table, term) do
    [[count]] = query!("SELECT count(*) FROM #{table} WHERE #{table} MATCH ?", [term]).rows
    count
  end

  defp query!(statement, params \\ []), do: SQL.query!(Repo, statement, params)
end
