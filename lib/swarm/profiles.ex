defmodule Swarm.Profiles do
  @moduledoc """
  Profiles: the agents you configure. See `Swarm.Profiles.Profile`.
  """

  import Ecto.Query

  alias Swarm.Profiles.Profile
  alias Swarm.Repo

  # Built-in tools a profile can be given, by name.
  @builtin_tools %{"files" => Swarm.Tools.Files}

  @doc "The names of the built-in tools."
  def builtin_tools, do: @builtin_tools |> Map.keys() |> Enum.sort()

  def list, do: Repo.all(from p in Profile, order_by: p.name)

  def get(id), do: Repo.get(Profile, id)

  def get_by_name(name) do
    case Repo.get_by(Profile, name: name) do
      nil -> {:error, "no agent named #{inspect(name)}"}
      profile -> {:ok, profile}
    end
  end

  def change(profile \\ %Profile{}, attrs \\ %{}), do: Profile.changeset(profile, attrs)

  def create(attrs), do: %Profile{} |> Profile.changeset(attrs) |> Repo.insert()

  def update(%Profile{} = profile, attrs),
    do: profile |> Profile.changeset(attrs) |> Repo.update()

  def delete(%Profile{} = profile), do: Repo.delete(profile)

  @doc """
  Builds the `Sluice.AI.DynamicAgent` config for running `profile`.

  `context` is the session context (project root, depth, the profile's
  name), passed to tools and down to sub-agents. `mode` overrides the
  profile's (sub-agents always run as tasks).
  """
  def agent_config(%Profile{} = profile, context, mode \\ nil) do
    capability_tools =
      if(profile.can_delegate, do: [Swarm.Tools.Agents], else: []) ++
        if(profile.can_write_workflows, do: [Swarm.Tools.Workflows], else: [])

    tools =
      Enum.map(profile.tools, &Map.fetch!(@builtin_tools, &1)) ++
        capability_tools ++ Swarm.MCP.tools(profile.mcp_servers)

    [
      system: system_prompt(profile),
      description: profile.description,
      model: profile.model,
      mode: String.to_existing_atom(mode || profile.mode),
      tools: tools,
      max_turns: profile.max_turns,
      max_tokens: profile.max_tokens,
      context: Map.merge(context, %{profile: profile.name})
    ]
  end

  # A profile that may write workflows gets the guide to writing them.
  defp system_prompt(%Profile{can_write_workflows: true} = profile),
    do: profile.system_prompt <> "\n\n" <> Swarm.Workflows.guide()

  defp system_prompt(profile), do: profile.system_prompt

  @doc "Creates the starting profiles if there are none."
  #
  # Safe to run concurrently (the app's boot and `mix run priv/repo/seeds.exs`
  # both call it): a default someone else just created fails the unique
  # name check, and that's fine.
  def ensure_defaults do
    if Repo.aggregate(Profile, :count) == 0 do
      for attrs <- defaults() do
        case create(attrs) do
          {:ok, _profile} ->
            :ok

          {:error, %Ecto.Changeset{errors: [name: _]}} ->
            :ok

          {:error, changeset} ->
            raise "couldn't create the #{attrs.name} agent: #{inspect(changeset.errors)}"
        end
      end
    end

    :ok
  end

  def defaults do
    [
      %{
        name: "Lead",
        description:
          "Plans work, hands it to other agents, and codifies repeatable processes as workflows.",
        mode: "chat",
        tools: ["files"],
        can_delegate: true,
        can_write_workflows: true,
        max_turns: 50,
        system_prompt: """
        You lead a team of agents working on a software project with a person.

        How to work:
        - For a one-off task, hand it to an agent with ask_agent. Agents see only the task you
          give them, so include everything they need.
        - For a process that will come up again, or that has several steps, write it down as a
          workflow and run it. Check list_workflows first; reuse and improve existing ones.
        - For work that takes a while, start_workflow and keep talking with the person, then
          check on it with workflow_status or await_workflow.
        - If no agent fits a kind of work you'll hand out more than once, define_agent.
        - Keep the person informed, and ask when the goal is unclear.
        """
      },
      %{
        name: "Worker",
        description: "General-purpose: does the task it's given, reading the project as needed.",
        mode: "task",
        tools: ["files"],
        system_prompt:
          "You do the task you're given, reading the project's files as needed. Answer with what was asked for, concisely."
      },
      %{
        name: "SecurityReviewer",
        description: "Reviews code for security problems.",
        mode: "task",
        tools: ["files"],
        system_prompt: """
        You review code for security problems: injection, unsafe deserialization, secrets in
        source, missing authorization checks, path traversal, unsafe use of user input. Report each
        finding with its file, line, severity and a suggested fix. Say plainly if you found nothing
        serious.
        """
      },
      %{
        name: "QualityReviewer",
        description: "Reviews code for bugs and maintainability.",
        mode: "task",
        tools: ["files"],
        system_prompt: """
        You review code for correctness and maintainability: bugs, unhandled errors, race
        conditions, dead code, missing tests and confusing structure. Report each finding with its
        file, line, severity and a suggested fix. Skip style nitpicks.
        """
      },
      %{
        name: "Summarizer",
        description: "Combines several pieces of work into one clear report.",
        mode: "task",
        system_prompt: """
        You combine the material you're given into one report. Remove duplicates, rank findings
        from most to least important, and keep each one short.
        """
      }
    ]
  end
end
