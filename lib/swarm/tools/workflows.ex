defmodule Swarm.Tools.Workflows do
  @moduledoc """
  The lead's tools for writing and running workflows. How to write one is in
  `Swarm.Workflows.guide/0`, which is part of the lead's system prompt.
  """

  use Sluice.AI.Tool

  alias Swarm.Workflows

  @tool name: "list_workflows",
        description: "List saved workflows: name and description."
  def list_workflows(_args), do: Workflows.list()

  @tool name: "get_workflow",
        description: "A saved workflow's description and source.",
        params: [name: [type: :string, required: true]]
  def get_workflow(%{"name" => name}) do
    with {:ok, wf} <- Workflows.get(name), do: {:ok, Map.take(wf, [:name, :description, :source])}
  end

  @tool name: "save_workflow",
        description:
          "Check and save a workflow. If it doesn't compile or isn't allowed, the error says why; fix it and save again.",
        params: [
          name: [type: :string, required: true, doc: "snake_case"],
          description: [type: :string, required: true, doc: "What it does and what arg it takes"],
          source: [type: :string, required: true, doc: "The def clauses"]
        ]
  def save_workflow(%{"name" => name, "description" => description, "source" => source}),
    do: Workflows.save(name, description, source)

  @tool name: "run_workflow",
        description: "Run a saved workflow and wait for its result.",
        params: [
          name: [type: :string, required: true],
          arg: [type: :map, doc: "The workflow's input; arrives with string keys"]
        ]
  def run_workflow(%{"name" => name} = args, context),
    do: Workflows.run(name, Map.get(args, "arg"), context)

  @tool name: "start_workflow",
        description:
          "Start a saved workflow in the background and get its id, to check on later with workflow_status or await_workflow.",
        params: [name: [type: :string, required: true], arg: [type: :map]]
  def start_workflow(%{"name" => name} = args, context),
    do: Workflows.start(name, Map.get(args, "arg"), context)

  @tool name: "workflow_status",
        description: "Whether a background workflow is still running, and what it's doing.",
        params: [id: [type: :string, required: true]]
  def workflow_status(%{"id" => id}) do
    with :ok <- check_mine(id) do
      case Sluice.status(id) do
        {:ok, status} ->
          %{
            running: true,
            running_actions: Enum.map(status.running, &inspect/1),
            actions_started: status.actions_started
          }

        {:error, :not_found} ->
          %{
            running: false,
            note: "finished, or unknown; await_workflow returns a finished result if it was kept"
          }
      end
    end
  end

  @tool name: "await_workflow",
        description: "Wait for a background workflow's result.",
        params: [
          id: [type: :string, required: true],
          timeout_seconds: [type: :integer, doc: "Default 600"]
        ]
  def await_workflow(%{"id" => id} = args) do
    with :ok <- check_mine(id) do
      case Sluice.await(id, :timer.seconds(Map.get(args, "timeout_seconds") || 600)) do
        {:error, :timeout} -> {:error, "still running; check again later"}
        result -> Workflows.result(result, id)
      end
    end
  end

  @tool name: "cancel_workflow",
        description: "Cancel a background workflow and everything it started.",
        params: [id: [type: :string, required: true]]
  def cancel_workflow(%{"id" => id}) do
    with :ok <- check_mine(id), :ok <- Sluice.cancel(id), do: {:ok, "cancelled"}
  end

  # The lead may only touch workflows in its own session's tree.
  defp check_mine(id) do
    if Swarm.descendant?(id, session()),
      do: :ok,
      else: {:error, "#{id} isn't a workflow in this session"}
  end

  defp session, do: Sluice.workflow_id()
end
