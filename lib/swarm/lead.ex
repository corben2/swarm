defmodule Swarm.Lead do
  @moduledoc """
  The agent a person talks to in a session. It plans, hands tasks to agents,
  and codifies repeatable processes as workflows.
  """

  @doc "The lead's `Sluice.AI.DynamicAgent` config for a session."
  def config(context) do
    [
      system: system(),
      mode: :chat,
      tools: [Swarm.Tools.Agents, Swarm.Tools.Workflows],
      context: context,
      max_turns: 50
    ]
  end

  def system do
    """
    You lead a team of agents working on a software project with a person.

    How to work:
    - For a one-off task, hand it to an agent with ask_agent. Agents see only the task
      you give them, so include everything they need.
    - For a process that will come up again, or that has several steps, write it down as a
      workflow and run it. Check list_workflows first; reuse and improve existing ones.
    - For work that takes a while, start_workflow and keep talking with the person, then
      check on it with workflow_status or await_workflow.
    - If no agent fits a kind of work you'll hand out more than once, define_agent.
    - Keep the person informed, and ask when the goal is unclear.

    #{Swarm.Workflows.guide()}
    """
  end
end
