defmodule Swarm.Agents do
  @moduledoc """
  The agents a swarm can run, by name, defined at runtime.

  An agent is a `Sluice.AI.DynamicAgent` config: a system prompt, a
  description other agents see, and tools chosen from `tools/0`. The lead
  agent (and code) can define new ones with `define/2`. A few general ones
  are defined when the swarm starts.

  Agents run with the session context (the project root), so a tool like
  Files reads only that project, whatever the agent asks for.
  """

  use GenServer

  @table __MODULE__
  @name_format ~r/^[A-Za-z][A-Za-z0-9_]{0,63}$/

  # The tools agents may be given, by the name agents use for them.
  @tools %{"files" => Swarm.Tools.Files}

  @defaults %{
    "Worker" => %{
      description: "General-purpose: does the task it's given, reading the project as needed.",
      system:
        "You do the task you're given, reading the project's files as needed. Answer with what was asked for, concisely.",
      tools: ["files"]
    },
    "SecurityReviewer" => %{
      description: "Reviews code for security problems.",
      system: """
      You review code for security problems: injection, unsafe deserialization, secrets in
      source, missing authorization checks, path traversal, unsafe use of user input. Report
      each finding with its file, line, severity and a suggested fix. Say plainly if you found
      nothing serious.
      """,
      tools: ["files"]
    },
    "QualityReviewer" => %{
      description: "Reviews code for bugs and maintainability.",
      system: """
      You review code for correctness and maintainability: bugs, unhandled errors, race
      conditions, dead code, missing tests and confusing structure. Report each finding with its
      file, line, severity and a suggested fix. Skip style nitpicks.
      """,
      tools: ["files"]
    },
    "Summarizer" => %{
      description: "Combines several pieces of work into one clear report.",
      system: """
      You combine the material you're given into one report. Remove duplicates, rank findings
      from most to least important, and keep each one short.
      """,
      tools: []
    }
  }

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    for {name, definition} <- @defaults, do: :ets.insert(@table, {name, definition})
    {:ok, nil}
  end

  @doc "The names of the tools agents can be given."
  def tools, do: @tools |> Map.keys() |> Enum.sort()

  @doc "Every agent's name and description."
  def list do
    @table
    |> :ets.tab2list()
    |> Enum.map(fn {name, d} -> %{name: name, description: d.description, tools: d.tools} end)
    |> Enum.sort_by(& &1.name)
  end

  @doc "An agent's definition."
  def get(name) do
    case :ets.lookup(@table, name) do
      [{^name, definition}] -> {:ok, definition}
      [] -> {:error, "no agent named #{inspect(name)}; agents: #{Enum.join(names(), ", ")}"}
    end
  end

  @doc "`:ok` if an agent with this name exists."
  def check(name), do: with({:ok, _} <- get(name), do: :ok)

  @doc """
  Defines (or redefines) an agent. Takes `:description`, `:system` and
  `:tools` (names from `tools/0`).
  """
  def define(name, definition) when is_binary(name) and is_map(definition) do
    tools = Map.get(definition, :tools, [])

    cond do
      not Regex.match?(@name_format, name) ->
        {:error, "agent names are like \"DocWriter\": letters, digits and underscores"}

      not is_binary(Map.get(definition, :system)) or Map.get(definition, :system) == "" ->
        {:error, "give the agent a system prompt"}

      not is_binary(Map.get(definition, :description)) or Map.get(definition, :description) == "" ->
        {:error, "describe what the agent does, for other agents"}

      not is_list(tools) or Enum.any?(tools, &(&1 not in tools())) ->
        {:error, "tools must be a list of: #{Enum.join(tools(), ", ")}"}

      true ->
        :ets.insert(@table, {name, Map.take(definition, [:description, :system, :tools])})
        {:ok, name}
    end
  end

  @doc """
  Runs agent `name` on `task` with the session `context`, and returns its
  answer. From inside an action, the agent runs as a child of the action's
  workflow.
  """
  def run(name, task, context) do
    with {:ok, definition} <- get(name) do
      config = [
        system: definition.system,
        description: definition.description,
        tools: Enum.map(definition.tools, &Map.fetch!(@tools, &1)),
        context: context
      ]

      Sluice.AI.DynamicAgent
      |> Sluice.AI.run(%{config: config, input: task}, Swarm.child_opts(owner: true))
      |> case do
        {:ok, %{text: text}} -> {:ok, text || ""}
        {:error, reason} -> {:error, "#{name} failed: #{inspect(reason)}"}
      end
    end
  end

  @doc "Resets to the default agents. Meant for tests."
  def reset do
    :ets.delete_all_objects(@table)
    for {name, definition} <- @defaults, do: :ets.insert(@table, {name, definition})
    :ok
  end

  defp names, do: @table |> :ets.tab2list() |> Enum.map(&elem(&1, 0)) |> Enum.sort()
end
