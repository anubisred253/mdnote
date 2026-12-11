defmodule MDNote.LibraryRecoveryTest do
  use ExUnit.Case
  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL
  alias MDNote.{Library, LibraryFixture, Repo}
  alias MDNote.Library.{Journal, Note, Operation, Paths, Server}

  @moduletag :tmp_dir
  setup context do
    %{root: root} = LibraryFixture.checkout(context)
    {:ok, notebook} = Library.create_notebook(%{"name" => "恢复"})

    {:ok, note} =
      Library.create_note(%{"notebook_id" => notebook.id, "title" => "样本", "content" => "原始"})

    %{root: root, note: note}
  end

  test "replays a durable intent that had not changed the original file", %{
    root: root,
    note: note
  } do
    {:ok, staged} = record_replacement(root, note, "恢复后")
    assert File.read!(Path.join(root, note.relative_path)) == "原始"
    assert Repo.get!(Note, note.id).revision == 1

    assert {:ok, %{content: "恢复后", revision: 2}} = Library.get_note(note.id)
    assert Repo.get!(Note, note.id).revision == 2
    assert Repo.aggregate(Operation, :count) == 0
    refute File.exists?(Path.join(root, staged))
  end

  test "retains a pending intent when SQLite fails after the atomic replacement and recovers once",
       %{root: root, note: note} do
    SQL.query!(Repo, """
    CREATE TEMP TRIGGER fail_note_update BEFORE UPDATE ON notes
    BEGIN SELECT RAISE(ABORT, 'simulated SQLite failure'); END
    """)

    capture_log(fn ->
      assert {:error, :storage_unavailable} =
               Library.save_note(note.id, %{"content" => "新正文", "base_revision" => 1})

      assert {:error, :recovery_required} = Library.get_note(note.id)
    end)

    assert File.read!(Path.join(root, note.relative_path)) == "新正文"
    assert Repo.get!(Note, note.id).revision == 1
    assert [%{state: "pending"}] = Repo.all(Operation)
    SQL.query!(Repo, "DROP TRIGGER fail_note_update")

    :ok = Supervisor.terminate_child(MDNote.Supervisor, Server)
    {:ok, _pid} = Supervisor.restart_child(MDNote.Supervisor, Server)
    :ok = LibraryFixture.allow_server()

    assert {:ok, %{content: "新正文", revision: 2}} = Library.get_note(note.id)
    assert {:ok, %{revision: 2}} = Library.get_note(note.id)
    assert Repo.aggregate(Operation, :count) == 0
  end

  test "halts recovery on an unexpected external file and leaves both versions untouched",
       %{root: root, note: note} do
    {:ok, staged} = record_replacement(root, note, "待提交")
    path = Path.join(root, note.relative_path)
    File.write!(path, "第三方修改")

    capture_log(fn ->
      assert {:error, :recovery_required} = Library.get_note(note.id)
      assert {:error, :recovery_required} = Library.create_notebook(%{"name" => "不能继续改写"})
    end)

    assert File.read!(path) == "第三方修改"
    assert File.read!(Path.join(root, staged)) == "待提交"
    assert Repo.get!(Note, note.id).revision == 1
    assert [%{state: "pending"}] = Repo.all(Operation)

    File.write!(path, "原始")
    assert {:ok, %{content: "待提交", revision: 2}} = Library.get_note(note.id)
  end

  test "cleans a committed deletion without replaying its metadata", %{root: root, note: note} do
    SQL.query!(Repo, """
    CREATE TEMP TRIGGER fail_intent_cleanup BEFORE DELETE ON library_operations
    BEGIN SELECT RAISE(ABORT, 'simulated cleanup failure'); END
    """)

    capture_log(fn -> assert :ok = Library.delete_note(note.id) end)
    refute Repo.get(Note, note.id)
    refute File.exists?(Path.join(root, note.relative_path))
    assert [%{state: "committed"}] = Repo.all(Operation)
    SQL.query!(Repo, "DROP TRIGGER fail_intent_cleanup")
    assert {:error, :not_found} = Library.get_note(note.id)
    assert Repo.aggregate(Operation, :count) == 0
    assert File.ls!(Path.join(root, "runtime/journal")) == []
  end

  defp record_replacement(root, note, body) do
    id = Ecto.UUID.generate()
    staged = Paths.stage(id)
    current = Repo.get!(Note, note.id)
    hash = Paths.digest(body)
    :ok = Paths.write_stage(root, staged, body)

    {:ok, _} =
      Journal.record(
        id,
        Journal.transfer(
          "replace",
          staged,
          note.relative_path,
          Paths.file_fingerprint(current.content_hash),
          Paths.file_fingerprint(hash)
        ),
        [
          Journal.mutation("update", "note", note.id, %{
            content_hash: hash,
            revision: 2,
            excerpt: body
          })
        ]
      )

    {:ok, staged}
  end
end
