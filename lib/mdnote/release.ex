defmodule MDNote.Release do
  @moduledoc false

  alias MDNote.{Accounts, Repo}
  alias MDNote.Library.Paths

  def migrate do
    load_app()
    :ok = Paths.layout(Application.fetch_env!(:mdnote, :data_dir))
    File.mkdir_p!(Path.dirname(Repo.config()[:database]))
    with_repo!(&Ecto.Migrator.run(&1, :up, all: true))
  end

  def create_user do
    load_app()
    username = System.fetch_env!("MDNOTE_INITIAL_USERNAME")

    password =
      case IO.read(:stdio, :line) do
        line when is_binary(line) ->
          String.trim_trailing(line, "\n") |> String.trim_trailing("\r")

        _ ->
          raise "Provide the initial password on standard input"
      end

    case with_repo!(fn _repo -> Accounts.create_user(username, password) end) do
      {:ok, _} ->
        IO.puts("MDNote account created")

      {:error, :account_exists} ->
        raise "The MDNote account already exists"

      {:error, :invalid_username} ->
        raise "Use a 1–64 byte username without whitespace"

      {:error, :invalid_password} ->
        raise "Use a password of at least 12 characters (max 1024 bytes)"

      {:error, _} ->
        raise "The account could not be created"
    end
  end

  defp load_app do
    case Application.load(:mdnote) do
      :ok -> :ok
      {:error, {:already_loaded, :mdnote}} -> :ok
    end
  end

  defp with_repo!(function) do
    case Ecto.Migrator.with_repo(Repo, function) do
      {:ok, result, _started} -> result
      {:error, reason} -> raise "Could not open the MDNote database: #{inspect(reason)}"
    end
  end
end
