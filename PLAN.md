# Plan: Swarm as a general agent orchestrator

Goal for tomorrow: a Phoenix app you can run at work (`mix phx.server` +
Postgres), where you configure agents in a UI, chat with them or trigger them
by webhook/API, watch the swarm they build live, and everything survives a
restart.

Status markers: `[ ]` todo, `[x]` done, `[~]` partly done / see notes.

## Decisions (from you, Nov 29)

- **Provider-agnostic.** Each profile names a ReqLLM `"provider:model"`; no
  provider is hard-wired. `SWARM_MODEL` sets the default for new profiles.
- **Runs on your laptop, on localhost.** Password-protected UI; API and
  webhooks on localhost.
- **Postgres in Docker for now, any Ecto database later (maybe MSSQL).** All
  schemas and queries stick to portable Ecto: no `ON CONFLICT` (MSSQL's
  adapter lacks it), no jsonb, arrays or partial-index-only logic.
  `sluice_ecto` gets the same treatment. Tested on Postgres; portability
  checked where I can without an MSSQL server.
- **MCP: both local (stdio) and remote (HTTP) servers.**

## Core idea

- **Profile** = a configured agent: model, system prompt, tools, MCP servers,
  which agents it may hand work to, whether it may write/run workflows, chat
  or task mode, budgets, project root. Any profile can be a "lead".
- **Session** = a running profile: a durable Sluice tree. Started from the UI
  (chat), the API, a webhook, or a schedule.
- **Swarm powers are a capability, not a role.** A profile with
  `can_delegate` gets ask/define-agent tools; with `can_write_workflows` it
  gets the workflow tools. Sub-agents inherit only what their profile grants,
  scoped to their own subtree, so a sub-agent can spawn its own swarm.
- **Context stays explicit.** A sub-agent gets its task and its own profile,
  never the parent's conversation. Code-supplied context (project root,
  credentials, trigger payload) flows down and models can't change it.

## Phase 1: App skeleton and persistence (must-have)

- [x] Turn `swarm` into a Phoenix LiveView app (keep the existing modules),
      with Postgres via Ecto, `docker-compose.yml` for Postgres, `.env.example`.
- [x] Sluice journal on `sluice_ecto`; `Sluice.resume_all()` on boot.
- [x] Ecto schemas: `profiles`, `workflows` (with versions), `sessions`
      (id, profile, trigger, status, result, timestamps), `session_messages`
      (durable chat inbox: messages persist until delivered), `triggers`,
      `trigger_runs`, `mcp_servers`.
- [x] Move agent definitions and workflows from ETS to Postgres, so resumed
      sessions find the agents and workflows they use.
- [x] Seed profiles: a general Lead (delegates + writes workflows), Worker,
      SecurityReviewer, QualityReviewer, Summarizer.

## Phase 2: General orchestrator (must-have)

- [x] `Swarm.Profiles`: CRUD + validation; build a `Sluice.AI.DynamicAgent`
      config from a profile (tools from built-ins + MCP, capabilities, budgets).
- [x] Sessions API: `Swarm.Sessions.start(profile, input, trigger)`, list,
      get, send message, finish, cancel; status kept in Postgres from Sluice
      events (a small listener per session).
- [x] Capabilities: delegation tools (`ask_agent`, `define_agent`,
      `list_agents`) and workflow tools, granted per profile; sub-agents get
      them only if their profile allows; `check_mine` scoped to the caller's
      own subtree (works for sub-agents too).
- [x] Workflow actions can run any profile by name (not just the defaults),
      with the session context.
- [~] Session-wide guardrails: max depth, max total agents, token budget
      across the whole tree (sum usage from events; cancel the tree when over).

## Phase 3: Triggers (must-have: API + webhook; should: schedule)

- [x] `POST /api/sessions` (bearer token) to start a profile with input;
      `GET /api/sessions/:id` for status/result; `POST /api/sessions/:id/messages`.
- [x] Webhooks: `POST /hooks/:trigger_id` with a per-trigger secret (header or
      HMAC). The trigger maps the payload to the agent's input with a template
      (`{{payload.title}}`), and the raw payload goes into the agent's context.
- [~] Trigger runs recorded (payload, session, outcome); optional callback URL.
- [x] Scheduled triggers (cron) via a small scheduler process (or Oban if
      worth it).

## Phase 4: MCP tools (should-have)

- [x] MCP client for stdio and HTTP servers (use an existing Elixir MCP
      client library if one fits; otherwise a minimal JSON-RPC client).
- [x] `sluice_ai`: tools defined as data at runtime (name, description, JSON
      schema, executor MFA), not only `use Sluice.AI.Tool` modules.
- [x] MCP servers configured in the UI (command/args/env or URL/headers);
      their tools listed and selectable per profile.
- [x] Secrets (API keys, MCP env) kept out of the journal and model context.

## Phase 5: LiveView UI (must-have)

- [x] Auth: single password from env (it may hold work code and credentials).
- [x] Profiles: list/create/edit (prompt, model, tools, MCP servers,
      sub-agents, capabilities, mode, budgets, root).
- [x] Sessions: list with status; start a chat with any profile.
- [x] Session page: chat with the agent; live swarm tree (nodes: agents and
      workflows, status, current action); click a node for its messages, tool
      calls, outputs, tokens; cancel any node.
- [x] Workflows: library, source view, versions, delete.
- [x] Triggers: create/edit, copy webhook URL + secret, recent runs.

## Phase 6: Ship it (must-have)

- [x] README quickstart: Postgres up, `mix setup`, env vars, `mix phx.server`.
- [x] End-to-end tests with the fake model: UI chat, webhook-triggered task,
      a sub-agent writing and running its own workflow, crash and resume.
- [x] Commit everything (local commits only, no pushes).

## Later

- Approval steps for risky tools, shown in the UI.
- Streaming tokens into the chat.
- Per-agent context control (`context/2`, per-tool context policies, `ask`
  as a building block) from the earlier discussion.
- Replacing Legion's sandbox (vendor or Popcorn).

## Risks and notes

- **Untested with a real model.** Everything is tested with a scripted
  model. Do a short real run first thing tomorrow with your API key.
- **Work data.** Agents send code to the model provider; check that your
  company allows that provider for this code.
- **Exposure.** Webhooks mean an inbound endpoint. Keep it on localhost or
  behind your VPN unless auth is in place.
- **Agent-written code** runs in Legion's sandbox and can only start agents
  and workflows; MCP tools are where real side effects live, so grant them
  per profile deliberately.

## Where things stand (end of Nov 29 night)

Everything above marked done is built and tested with a scripted model.
Notes on the partial items:

- **Guardrails:** max depth (agents 4, workflows 3), a session-wide token
  budget (2M by default, cancels the whole tree), per-agent turn and token
  limits, and 50 actions per workflow run are in. A cap on the total number
  of agents per session isn't.
- **Trigger runs** are recorded and shown in the UI; there's no callback
  URL yet (poll `GET /api/sessions/:id` instead).

### Try first, tomorrow

1. `docker compose up -d`, `cp .env.example .env`, fill in `SWARM_MODEL`,
   the provider's API key and `SWARM_PASSWORD`, then `mix setup` and
   `mix phx.server`.
2. A short real run: start a **Worker** session on a small folder ("list
   the files and summarize the README"). It's the first time any of this
   has talked to a real model, so this is the thing most likely to need a
   fix.
3. Then a **Lead** session with a bigger task, and watch the tree.

### Next, when you want them

- Approval steps for risky (MCP) tools, shown in the UI.
- Streaming the agent's reply into the chat as it's written.
- Context controls (`context/2`, per-tool context, `ask` as a building
  block), and journal compaction for long conversations.
- A cap on agents per session; a callback URL for triggers.
- Replacing Legion's sandbox; MSSQL tested for real.
