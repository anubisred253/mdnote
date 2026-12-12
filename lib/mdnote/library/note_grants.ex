defmodule MDNote.Library.NoteGrants do
  @moduledoc false
  use GenServer

  @lifetime 30 * 60
  @max_grants 128

  def start_link(_), do: GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  def issue(note, session, key), do: GenServer.call(__MODULE__, {:issue, note, session, key})
  def key(note, {session, token}), do: GenServer.call(__MODULE__, {:key, note, session, token})
  def key(_, _), do: {:error, :note_locked}
  def close(session, token), do: GenServer.call(__MODULE__, {:close, session, token})
  def revoke_note(id), do: GenServer.call(__MODULE__, {:revoke_note, id})
  def revoke_session(session), do: GenServer.call(__MODULE__, {:revoke_session, session})
  def revoke_all, do: GenServer.call(__MODULE__, :revoke_all)

  @impl true
  def init(state) do
    schedule_cleanup()
    {:ok, state}
  end

  @impl true
  def format_status(status) do
    status
    |> Map.replace(:state, :redacted)
    |> Map.replace(:message, :redacted)
    |> Map.replace(:log, [])
  end

  @impl true
  def handle_call({:issue, note, session, key}, _, grants) do
    grants = prune(grants)

    if map_size(grants) < @max_grants and is_binary(session) do
      token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
      grant = {note.id, note.key_envelope, session, key, now() + @lifetime}
      {:reply, {:ok, token}, Map.put(grants, token, grant)}
    else
      {:reply, {:error, :too_many_unlocks}, grants}
    end
  end

  def handle_call({:key, note, session, token}, _, grants) do
    grants = prune(grants)

    case grants[token] do
      {id, envelope, ^session, key, _} when id == note.id and envelope == note.key_envelope ->
        {:reply, {:ok, key},
         Map.put(grants, token, {id, envelope, session, key, now() + @lifetime})}

      _ ->
        {:reply, {:error, :note_locked}, grants}
    end
  end

  def handle_call({:close, session, token}, _, grants) do
    case grants[token] do
      {_, _, ^session, _, _} -> {:reply, :ok, Map.delete(grants, token)}
      _ -> {:reply, :ok, grants}
    end
  end

  def handle_call({:revoke_note, id}, _, grants),
    do: {:reply, :ok, Map.reject(grants, fn {_, {note, _, _, _, _}} -> note == id end)}

  def handle_call({:revoke_session, session}, _, grants),
    do: {:reply, :ok, Map.reject(grants, fn {_, {_, _, owner, _, _}} -> owner == session end)}

  def handle_call(:revoke_all, _, _grants), do: {:reply, :ok, %{}}

  @impl true
  def handle_info(:cleanup, grants) do
    schedule_cleanup()
    {:noreply, prune(grants)}
  end

  defp prune(grants) do
    time = now()
    Map.reject(grants, fn {_, {_, _, _, _, expires}} -> expires <= time end)
  end

  defp now, do: System.monotonic_time(:second)
  defp schedule_cleanup, do: Process.send_after(self(), :cleanup, 60_000)
end
