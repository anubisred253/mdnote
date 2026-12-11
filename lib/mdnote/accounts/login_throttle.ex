defmodule MDNote.Accounts.LoginThrottle do
  @moduledoc false

  use GenServer

  @window 60
  @client_limit 5
  @global_limit 30

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  def take(client), do: GenServer.call(__MODULE__, client)

  @impl true
  def init(nil), do: {:ok, nil}

  @impl true
  def handle_call(client, _from, state) do
    now = System.monotonic_time(:second)
    {deadline, total, clients} = current_window(state, now)
    count = Map.get(clients, client, 0)

    if count < @client_limit and total < @global_limit do
      {:reply, :ok, {deadline, total + 1, Map.put(clients, client, count + 1)}}
    else
      {:reply, {:error, {:rate_limited, max(1, deadline - now)}}, {deadline, total, clients}}
    end
  end

  defp current_window({deadline, _, _} = state, now) when deadline > now, do: state
  defp current_window(_, now), do: {now + @window, 0, %{}}
end
