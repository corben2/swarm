# Swarm

A swarm orchestrator built on [Sluice](../sluice) and
[Sluice.AI](../sluice_ai). Every agent, and every workflow agents write, is
a Sluice workflow, so a session is one tree: you can watch every step,
cancel the whole thing, and (with a journal) resume it after a restart.

- **The lead** (`Swarm.Lead`) is the chat agent a person talks to. It hands
  tasks to agents, writes workflows for repeatable processes, and runs them,
  in the foreground or in the background.
- **Agents** (`Swarm.Agents`) are defined at runtime: a system prompt, a
  description and tools. A few general ones exist from the start, and the
  lead can define more. Each agent gets only its task, never the lead's
  conversation.
- **Workflows** (`Swarm.Workflows`) are Sluices written by agents, as Elixir
  `def` clauses. They're checked when saved and run in a sandbox
  (`Swarm.Sandbox`, Legion's Elixir sandbox, the only part of Legion swarm
  uses). Their actions can only run agents and other workflows.
- **The project root** comes from the session and flows down to every
  agent's tools. Models and workflows can't change it.

## Running it

```sh
export ANTHROPIC_API_KEY=...            # or OPENAI_API_KEY, ...
export SWARM_MODEL="anthropic:<model>"  # any ReqLLM provider:model
iex -S mix
```

```elixir
{:ok, id} = Swarm.start_session("Review this project for security issues", root: "../sluice")
Sluice.subscribe(id)                 # every step, as {:sluice, id, event}
Swarm.tree(id)                       # what's running under the session
Swarm.send(id, "Now write that up as a reusable workflow")
Swarm.Workflows.list()
Swarm.finish(id)
```

For durability, configure a journal, for example
`config :sluice, journal: {Sluice.Ecto.Journal, repo: MyApp.Repo}`, and call
`Sluice.resume_all()` on boot.

## Tests

`mix test` needs no API key: the tests script the model.
