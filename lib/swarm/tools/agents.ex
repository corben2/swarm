defmodule Swarm.Tools.Agents do
  @moduledoc """
  The lead's tools for using and defining agents.
  """

  use Sluice.AI.Tool

  alias Swarm.Agents

  @tool name: "list_agents",
        description: "List the agents you can hand tasks to, with what each does."
  def list_agents(_args, context), do: Agents.list(context)

  @tool name: "ask_agent",
        description:
          "Hand a task to an agent and wait for its answer. The agent sees only the task, not this conversation, so include everything it needs.",
        params: [
          name: [type: :string, required: true],
          task: [type: :string, required: true]
        ]
  def ask_agent(%{"name" => name, "task" => task}, context), do: Agents.run(name, task, context)

  @tool name: "define_agent",
        description:
          "Define a new agent (or redefine one) for a kind of work you'll hand out more than once.",
        params: [
          name: [type: :string, required: true, doc: "Like DocWriter"],
          description: [
            type: :string,
            required: true,
            doc: "What it does, for whoever hands it work"
          ],
          system: [type: :string, required: true, doc: "Its system prompt"],
          tools: [type: {:list, :string}, doc: "Tool names: files"]
        ]
  def define_agent(%{"name" => name} = args) do
    Agents.define(name, %{
      description: args["description"],
      system_prompt: args["system"],
      tools: Map.get(args, "tools") || []
    })
  end
end
