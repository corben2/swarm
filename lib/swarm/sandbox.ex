defmodule Swarm.Sandbox do
  @moduledoc """
  Where agent-written workflow code is checked and run.

  Today this is `Legion.Sandbox.Elixir`: an AST check that only allows pure
  code (no processes, IO, `apply`, dynamic dispatch or modules outside an
  allowlist), and a runner that enforces time, memory and CPU limits.
  Swarm uses nothing else from Legion, so this module is the one place to
  change to swap in another sandbox.
  """

  @doc "Checks `code` without running it."
  @spec check(String.t()) :: :ok | {:error, String.t()}
  def check(code) do
    case Legion.Sandbox.Elixir.check(code, []) do
      :ok -> :ok
      {:error, reason} -> {:error, to_message(reason)}
    end
  end

  @doc "Runs `code` with `bindings` and returns its value."
  @spec run(String.t(), keyword(), timeout()) :: {:ok, any()} | {:error, String.t()}
  def run(code, bindings, timeout) do
    case Legion.Sandbox.Elixir.execute(code, timeout, [], bindings) do
      {:ok, {value, _bindings}} -> {:ok, value}
      {:error, reason} -> {:error, to_message(reason)}
    end
  end

  defp to_message(message) when is_binary(message), do: message
  defp to_message(other), do: inspect(other)
end
