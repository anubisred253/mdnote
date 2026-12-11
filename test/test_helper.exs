ExUnit.start()
Ecto.Adapters.SQL.Sandbox.mode(MDNote.Repo, :manual)

defmodule MDNote.LibraryFixture do
  alias Ecto.Adapters.SQL.Sandbox
  alias MDNote.Library.Server
  alias MDNote.Repo

  def checkout(%{tmp_dir: root}) do
    :ok = Sandbox.checkout(Repo)
    :ok = allow_server()
    previous_root = Application.fetch_env!(:mdnote, :data_dir)
    Application.put_env(:mdnote, :data_dir, root)

    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:mdnote, :data_dir, previous_root) end)
    %{root: root}
  end

  def allow_server do
    Sandbox.allow(Repo, self(), Process.whereis(Server))
  end
end
