defmodule Swarm.Agents do
  @moduledoc """
  Running agents: profiles (`Swarm.Profiles`) run as sub-agents, by name.

  A sub-agent gets only its task and its own profile (system prompt, tools,
  capabilities), never the caller's conversation. It runs with the session
  context (the project root), one level deeper, so a sub-agent whose
  profile allows it can start its own swarm.
  """

  alias Swarm.Profiles

  @max_depth 4

  @doc "The agents a caller can hand work to: name and description."
  def list(context \\ %{}) do
    allowed = delegates(context)

    for p <- Profiles.list(), allowed == [] or p.name in allowed, p.name != context[:profile] do
      %{name: p.name, description: p.description}
    end
  end

  @doc "`:ok` if an agent with this name exists."
  def check(name), do: with({:ok, _} <- Profiles.get_by_name(name), do: :ok)

  @doc """
  Defines (or redefines) an agent on behalf of another agent. Agents can
  set a description, system prompt and built-in tools; capabilities and
  MCP servers are for people to grant, in the UI.
  """
  def define(name, attrs) do
    attrs = Map.merge(Map.take(attrs, [:description, :system_prompt, :tools]), %{name: name})

    result =
      case Profiles.get_by_name(name) do
        {:ok, %{created_by: "agent"} = profile} ->
          Profiles.update(profile, attrs)

        {:ok, _person_made} ->
          {:error, "#{name} was set up by a person; choose another name"}

        {:error, _} ->
          Profiles.create(Map.merge(attrs, %{mode: "task", created_by: "agent"}))
      end

    case result do
      {:ok, profile} -> {:ok, profile.name}
      {:error, %Ecto.Changeset{} = changeset} -> {:error, errors(changeset)}
      {:error, message} -> {:error, message}
    end
  end

  @doc """
  Runs agent `name` on `task` with the caller's session `context`, and
  returns its answer. From inside an action, the agent runs as a child of
  the action's workflow.
  """
  def run(name, task, context) do
    depth = Map.get(context, :depth, 0) + 1

    with :ok <- check_depth(depth),
         :ok <- check_allowed(name, context),
         {:ok, profile} <- Profiles.get_by_name(name) do
      config = Profiles.agent_config(profile, Map.put(context, :depth, depth), "task")

      Sluice.AI.DynamicAgent
      |> Sluice.AI.run(%{config: config, input: task}, Swarm.child_opts(owner: true))
      |> case do
        {:ok, %{text: text}} -> {:ok, text || ""}
        {:error, reason} -> {:error, "#{name} failed: #{inspect(reason)}"}
      end
    end
  end

  defp check_depth(depth) when depth > @max_depth,
    do: {:error, "agents can only nest #{@max_depth} deep"}

  defp check_depth(_depth), do: :ok

  defp check_allowed(name, context) do
    case delegates(context) do
      [] -> :ok
      allowed -> if name in allowed, do: :ok, else: {:error, "you can't hand work to #{name}"}
    end
  end

  # Which profiles the calling agent may hand work to; [] means any.
  defp delegates(context) do
    with name when is_binary(name) <- context[:profile],
         {:ok, profile} <- Profiles.get_by_name(name) do
      profile.delegates
    else
      _ -> []
    end
  end

  defp errors(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {message, _opts} -> message end)
    |> Enum.map_join("; ", fn {field, messages} -> "#{field} #{Enum.join(messages, ", ")}" end)
  end
end
