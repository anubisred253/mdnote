defmodule MDNote.Library.Server do
  @moduledoc false

  use GenServer
  require Logger

  alias MDNote.Library
  alias MDNote.Library.{Journal, Paths}

  @index_independent [
    :list_notebooks,
    :list_notes,
    :get_note,
    :unlock_note,
    :get_attachment,
    :rebuild_search,
    :list_trash,
    :export_markdown
  ]

  def start_link(_args), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  def run(operation, args), do: GenServer.call(__MODULE__, {operation, args}, :infinity)

  @impl true
  def init(nil) do
    if Application.get_env(:mdnote, :recover_on_startup, true) do
      root = root()

      case recover(root) do
        :ok -> Journal.report_unclaimed_stages(root)
        {:error, reason} -> Logger.error("Library startup recovery paused (#{inspect(reason)})")
      end
    end

    {:ok, nil}
  end

  @impl true
  def format_status(status),
    do: status |> Map.replace(:message, :redacted) |> Map.replace(:log, [])

  @impl true
  def handle_call({operation, args}, _from, state) do
    root = root()

    result =
      case recover(root) do
        :ok ->
          Library.perform(root, operation, args)

        {:error, :search_index_unavailable} when operation in @index_independent ->
          result = Library.perform(root, operation, args)

          if operation == :rebuild_search and match?({:ok, _}, result) do
            with :ok <- Journal.recover(root), do: result
          else
            result
          end

        error ->
          error
      end

    {:reply, result, state}
  rescue
    error in [
      Exqlite.Error,
      DBConnection.ConnectionError,
      Ecto.ConstraintError,
      Ecto.InvalidChangesetError,
      Ecto.StaleEntryError,
      Ecto.NoResultsError
    ] ->
      Logger.error("Library request failed (#{inspect(error.__struct__)})")
      {:reply, {:error, :storage_unavailable}, state}
  end

  defp recover(root) do
    with :ok <- Paths.layout(root), do: Journal.recover(root)
  rescue
    error in [Exqlite.Error, DBConnection.ConnectionError] ->
      Logger.error("Library recovery failed (#{inspect(error.__struct__)})")
      {:error, :storage_unavailable}
  end

  defp root do
    :mdnote |> Application.fetch_env!(:data_dir) |> Path.expand()
  end
end
