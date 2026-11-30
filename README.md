# Swarm

An agent orchestrator built on [Sluice](../sluice). You set up agents in a
web UI: a prompt, a model, tools and MCP servers, and what they're allowed
to do. Then you chat with them, or trigger them from a webhook, a schedule
or the API.

Give an agent a big task and, if you've allowed it, it builds a swarm:
it hands pieces to other agents, and writes **workflows**, Sluices that
codify a process, so it runs the same way every time. Sub-agents can do
the same. The whole swarm is one tree of Sluice workflows that you can
watch live, cancel, and resume after a restart.

## Quickstart

Swarm uses three libraries from sibling folders:

```
~/Code/sluice        # on the feature/parent-links branch
~/Code/sluice_ai
~/Code/sluice_ecto
~/Code/swarm
```

```sh
cd ~/Code/swarm
docker compose up -d          # Postgres on localhost:5432
cp .env.example .env          # then set SWARM_MODEL, an API key, SWARM_PASSWORD
mix setup                     # deps, database, default agents, assets
mix phx.server                # http://localhost:4000
```

Then:

1. On **Sessions**, pick an agent (start with **Lead**), give it a project
   folder (agents can read it, not write it), and say what you want.
2. Watch the swarm on the right: click any agent or workflow to see its
   conversation, tool calls and state.
3. Workflows agents write show up under **Workflows**. Agents they define
   show up under **Agents**, marked "made by an agent".

The model comes from `SWARM_MODEL` unless an agent's page sets one. It's a
[ReqLLM](https://hexdocs.pm/req_llm) `"provider:model"` string, so any
provider ReqLLM supports works, with its API key in the environment.

## Concepts

- **Agents** (`Swarm.Profiles`): system prompt, model, mode (chat waits for
  you after each answer; task stops at its answer), built-in tools, MCP
  servers, budgets, a default project folder, and two swarm powers:
  - **delegate**: hand tasks to other agents (`ask_agent`) and define new
    ones (`define_agent`). Optionally limited to certain agents.
  - **write workflows**: write, save and run Sluices (`save_workflow`,
    `run_workflow`, `start_workflow` for background work, and so on).

  A sub-agent gets only its task and its own profile, never the caller's
  conversation. Agents can define new agents but can't change ones you set
  up, and can't grant MCP servers or swarm powers; that's done in the UI.
- **Workflows** (`Swarm.Workflows`): Elixir `def init/1` and
  `def handle_output/2` clauses that agents write. They're checked when
  saved, run in a sandbox (pure code only), and their actions can only run
  agents and other workflows. Every saved version is kept.
- **Sessions** (`Swarm.Sessions`): a running agent and everything under it.
  The chat, status and token use are stored. A session's whole tree is
  recorded in the database, so it resumes after a crash or restart, without
  calling the model again for turns it already had.
- **Triggers** (`Swarm.Triggers`): start an agent as a task from a webhook
  (`POST /hooks/:name`, with the trigger's secret in `x-swarm-secret`, or
  signed like GitHub with `x-hub-signature-256`) or a cron schedule (UTC).
  A template turns the payload into the agent's task:
  `Review PR #{{payload.number}}: {{payload.title}}`.
- **MCP servers** (`Swarm.MCP`): local (stdio command) or remote (HTTP).
  Give an agent a server on its page; its tools appear as
  `<server>__<tool>`. Credentials stay on the server config, out of agents'
  context.

## API

Set `SWARM_API_TOKEN` to turn it on.

```sh
curl -X POST localhost:4000/api/sessions -H "authorization: Bearer $SWARM_API_TOKEN" \
  -H 'content-type: application/json' \
  -d '{"profile": "Worker", "input": "Summarize the README", "root": "/path/to/project", "mode": "task"}'
# => {"id": "s_..."}

curl localhost:4000/api/sessions/s_... -H "authorization: Bearer $SWARM_API_TOKEN"
curl -X POST localhost:4000/api/sessions/s_.../messages -H "authorization: Bearer $SWARM_API_TOKEN" \
  -H 'content-type: application/json' -d '{"text": "and the tests?"}'
curl -X POST localhost:4000/api/sessions/s_.../cancel -H "authorization: Bearer $SWARM_API_TOKEN"
```

## Configuration

| Variable | What it does |
|---|---|
| `SWARM_MODEL` | Default model, as a ReqLLM `"provider:model"` |
| `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, ... | The provider's key, read by ReqLLM |
| `SWARM_PASSWORD` | Password for the UI (without one, a banner warns it's open) |
| `SWARM_API_TOKEN` | Turns on the API, as its bearer token |
| `DATABASE_URL` | Another database (default: Postgres on localhost) |
| `PORT` | HTTP port (default 4000) |

These can go in a `.env` file in this folder (see `.env.example`).

A whole session may use 2,000,000 tokens across all its agents before
it's stopped (`config :swarm, :session_max_tokens`). Agents can also have
their own budget and a limit on model calls.

### Another database

Tables and queries stick to portable Ecto (no Postgres-only types,
indexes or upserts). To use another database, add its Ecto adapter's
driver to `mix.exs` (for MSSQL, `{:tds, "~> 2.3"}`), set
`config :swarm, repo_adapter: Ecto.Adapters.Tds` in `config/config.exs`,
and point `DATABASE_URL` at it. The Sluice journal is tested on Postgres
and SQLite; MSSQL is untested.

## Safety

- Run it on localhost (or behind your VPN) with `SWARM_PASSWORD` set.
  Webhooks are an inbound endpoint.
- Agents read the project folder through a read-only tool confined to that
  folder. MCP tools are where real side effects live, so grant servers to
  agents deliberately.
- Agent-written workflows run in a sandbox that allows only pure code, and
  can only start agents and workflows, up to 50 actions and 3 levels deep.
- Agents send code to your model provider. Check that's allowed for the
  code you point them at.

## Tests

```sh
mix test
```

The tests need Postgres (the docker-compose one works) and script the
model, so they need no API key. The MCP tests start a small Python MCP
server, so they need `python3`.
