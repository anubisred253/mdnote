defmodule Mix.Tasks.Mdnote.CreateUser do
  use Mix.Task

  @shortdoc "Creates the single MDNote account"
  @requirements ["app.start"]

  @impl true
  def run([username]) do
    password =
      System.get_env("MDNOTE_INITIAL_PASSWORD") ||
        Mix.raise("Set MDNOTE_INITIAL_PASSWORD for this command")

    case MDNote.Accounts.create_user(username, password) do
      {:ok, _} ->
        Mix.shell().info("MDNote account created")

      {:error, :account_exists} ->
        Mix.raise("The MDNote account already exists")

      {:error, :invalid_username} ->
        Mix.raise("Use a 1–64 byte username without whitespace")

      {:error, :invalid_password} ->
        Mix.raise("Use a password of at least 12 characters (max 1024 bytes)")

      {:error, _} ->
        Mix.raise("The account could not be created")
    end
  end

  def run(_), do: Mix.raise("Usage: mix mdnote.create_user USERNAME")
end
