defmodule Swarm.Triggers.Scheduler do
  @moduledoc "Checks scheduled triggers every 30 seconds and fires the ones that are due."
  use GenServer
  require Logger

  @interval :timer.seconds(30)

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Process.send_after(self(), :tick, @interval)
    {:ok, nil}
  end

  @impl true
  def handle_info(:tick, state) do
    try do
      for {name, {:error, reason}} <- Swarm.Triggers.fire_due() do
        Logger.warning("scheduled trigger #{name} couldn't start: #{inspect(reason)}")
      end
    rescue
      error -> Logger.error("checking scheduled triggers failed: #{Exception.message(error)}")
    end

    Process.send_after(self(), :tick, @interval)
    {:noreply, state}
  end
end
