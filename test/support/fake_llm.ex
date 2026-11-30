defmodule Swarm.FakeLLM do
  @moduledoc false
  # A scripted model. Each test sets a function from request to response,
  # usually deciding by the agent's system prompt and the last message.
  @behaviour Sluice.AI.LLM

  def respond_with(fun) when is_function(fun, 1), do: :persistent_term.put(__MODULE__, fun)

  @impl true
  def generate(request), do: :persistent_term.get(__MODULE__).(request)

  def text(text), do: {:ok, %{text: text, tool_calls: [], usage: %{input: 10, output: 5}}}

  def calls(calls) do
    tool_calls = for {id, name, args} <- calls, do: %{id: id, name: name, args: args}
    {:ok, %{text: "", tool_calls: tool_calls, usage: %{input: 10, output: 5}}}
  end

  def last(request), do: List.last(request.messages)

  # Which of the default agents is asking, from its system prompt.
  def who(%{system: system}) do
    cond do
      system =~ "security problems" -> "security"
      system =~ "correctness and maintainability" -> "quality"
      system =~ "combine the material" -> "summarizer"
      system =~ "lead a team" -> "lead"
      system =~ "You do the task you're given" -> "worker"
      true -> "worker"
    end
  end
end
