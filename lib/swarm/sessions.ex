defmodule Swarm.Sessions do
  @moduledoc """
  Sessions: a profile running as the root of a tree of Sluice workflows.

  A session starts from the UI (a chat), the API, a webhook or a schedule.
  Its status, chat messages and token use are kept in the database by a
  tracker process (`Swarm.Sessions.Tracker`), which also broadcasts every
  event in the tree on `Swarm.PubSub`, topic `"session:<id>"`, and session
  changes on `"sessions"`.
  """

  import Ecto.Query

  alias Swarm.{Profiles, Repo}
  alias Swarm.Sessions.{Message, Session, Tracker}

  @active ~w(running waiting)

  @doc """
  Starts a session of profile `profile_name` with `input` (or none, for a
  chat that starts with the person's first message).

  ## Options

    * `:root` - the project its agents can read. Defaults to the profile's.
    * `:trigger` - what started it, e.g. `"ui"`, `"api"`, `"webhook:deploys"`.
    * `:mode` - `"chat"` or `"task"`, overriding the profile's.
    * `:context` - extra context for its tools (e.g. a webhook payload).
  """
  def start(profile_name, input, opts \\ []) do
    with {:ok, profile} <- Profiles.get_by_name(profile_name) do
      id = Keyword.get_lazy(opts, :id, &new_id/0)
      root = Keyword.get(opts, :root) || profile.root
      root = if root, do: Path.expand(root)
      input = if is_binary(input) and String.trim(input) == "", do: nil, else: input

      context =
        Map.merge(Keyword.get(opts, :context, %{}), %{files_root: root, depth: 0, session: id})

      config = Profiles.agent_config(profile, context, Keyword.get(opts, :mode))

      session =
        Repo.insert!(%Session{
          id: id,
          profile_name: profile.name,
          trigger: Keyword.get(opts, :trigger, "ui"),
          root: root,
          input: input
        })

      if input, do: Repo.insert!(%Message{session_id: id, role: "user", content: input})

      case Tracker.start(id, {:start, %{config: config, input: input}}) do
        {:ok, _pid} ->
          broadcast_sessions(id)
          {:ok, session}

        {:error, reason} ->
          set(id, status: "failed", result: "could not start: #{inspect(reason)}")
          {:error, reason}
      end
    end
  end

  def list(limit \\ 100) do
    Repo.all(from s in Session, order_by: [desc: s.inserted_at], limit: ^limit)
  end

  def get(id), do: Repo.get(Session, id)

  def messages(id) do
    Repo.all(from m in Message, where: m.session_id == ^id, order_by: [asc: m.id])
  end

  @doc """
  Sends the person's next message. It's stored first, so it reaches the
  agent even if the app restarts before the agent reads it.
  """
  def send_message(id, text) do
    with %Session{status: status} when status in @active <- get(id) || :not_found do
      message =
        Repo.insert!(%Message{session_id: id, role: "user", content: text, delivered: false})

      :ok = Sluice.AI.send_input(id, text)
      broadcast(id, {:message, message})
      {:ok, message}
    else
      :not_found -> {:error, :not_found}
      %Session{} -> {:error, :finished}
    end
  end

  @doc "Ends a chat the next time its agent waits for input."
  def finish(id), do: Sluice.AI.finish(id)

  @doc "Cancels a session and everything running under it."
  def cancel(id), do: Sluice.cancel(id)

  @doc false
  # Restarts trackers for sessions that were active when the app stopped;
  # each resumes its session from the journal.
  def resume_all do
    for %Session{id: id} <- Repo.all(from s in Session, where: s.status in @active) do
      {id, Tracker.start(id, :resume)}
    end
  end

  @doc """
  The session's tree of workflows, as `%{id, module, label, children}`.
  Only what's running now.
  """
  def tree(id) do
    %{
      id: id,
      module: module_of(id),
      label: label(id),
      children: Enum.map(Sluice.children(id), &tree(&1.id))
    }
  end

  defp module_of(id) do
    case Sluice.status(id) do
      {:ok, %{module: module}} -> module
      _ -> nil
    end
  end

  # For an agent, its profile name; for a workflow, the workflow's name.
  defp label(id) do
    case Sluice.status(id) do
      {:ok, %{module: Sluice.AI.DynamicAgent}} ->
        case Sluice.status(id) do
          {:ok, %{state: %{opts: opts}}} -> get_in(opts, [:context, :profile]) || "agent"
          _ -> "agent"
        end

      {:ok, %{module: Swarm.AgentWorkflow, state: %{wf: %{name: name}}}} ->
        "workflow: " <> name

      _ ->
        "?"
    end
  end

  @doc false
  def set(id, fields) do
    {count, _} =
      Repo.update_all(from(s in Session, where: s.id == ^id),
        set: Keyword.put(fields, :updated_at, DateTime.utc_now())
      )

    if count > 0, do: broadcast_sessions(id)
    :ok
  end

  @doc false
  def add_message(id, role, content) do
    message = Repo.insert!(%Message{session_id: id, role: role, content: content})
    broadcast(id, {:message, message})
    message
  end

  @doc false
  # The agent read the person's oldest undelivered message.
  def mark_delivered(id) do
    case Repo.one(
           from m in Message,
             where: m.session_id == ^id and m.role == "user" and not m.delivered,
             order_by: [asc: m.id],
             limit: 1
         ) do
      nil ->
        :ok

      message ->
        Repo.update_all(from(m in Message, where: m.id == ^message.id), set: [delivered: true])
    end
  end

  @doc false
  def undelivered(id) do
    Repo.all(
      from m in Message,
        where: m.session_id == ^id and m.role == "user" and not m.delivered,
        order_by: [asc: m.id],
        select: m.content
    )
  end

  @doc false
  def broadcast(id, message),
    do: Phoenix.PubSub.broadcast(Swarm.PubSub, "session:" <> id, message)

  defp broadcast_sessions(id),
    do: Phoenix.PubSub.broadcast(Swarm.PubSub, "sessions", {:session_updated, id})

  defp new_id, do: "s_" <> Base.url_encode64(:rand.bytes(9), padding: false)
end
