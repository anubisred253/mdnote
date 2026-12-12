defmodule MDNote.Accounts.LoginThrottle do
  @moduledoc false

  use GenServer

  @window 60
  @client_limit 5
  @global_limit 30

  def start_link([]), do: start_link(__MODULE__)
  def start_link(name), do: GenServer.start_link(__MODULE__, nil, name: name)
  def take(client, server \\ __MODULE__), do: GenServer.call(server, client)
  def refund(client, server), do: GenServer.call(server, {:refund, client})

  @impl true
  def init(nil), do: {:ok, nil}

  @impl true
  def handle_call({:refund, client}, _from, state) do
    {deadline, total, clients} = current_window(state, System.monotonic_time(:second))
    count = Map.get(clients, client, 0)

    if count > 0 do
      remaining =
        if count == 1, do: Map.delete(clients, client), else: Map.put(clients, client, count - 1)

      {:reply, :ok, {deadline, total - 1, remaining}}
    else
      {:reply, :ok, {deadline, total, clients}}
    end
  end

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
