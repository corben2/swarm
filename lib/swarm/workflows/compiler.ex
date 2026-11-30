defmodule Swarm.Workflows.Compiler do
  @moduledoc """
  Turns agent-written Sluice workflows into code `Swarm.Sandbox` can run.

  An agent writes a workflow as a list of `def`/`defp` clauses, the way it
  would inside a Sluice module, but without `defmodule`:

      def init(arg), do: {:next, ..., state}
      def handle_output({tag, output}, state), do: ...
      defp helper(x), do: ...

  The sandbox doesn't allow `def` (or `defmodule`), so the clauses are
  rewritten into one anonymous function that dispatches on the function name,
  and calls between them are rewritten to go through it:

      dispatch = fn name, args, dispatch ->
        case {name, args} do
          {:init, [arg]} -> ...
          {:helper, [x]} -> ...
        end
      end

      dispatch.(callback, callback_args, dispatch)

  Pattern matching, guards, multiple clauses, helpers and pipes into helpers
  all keep working. The result is checked by `Swarm.Sandbox`, whose AST
  checker, which only allows pure code: no processes, IO, `apply` or calls to
  modules outside its allowlist.
  """

  @max_bytes 20_000
  # Parsing creates an atom for every identifier, and atoms are never freed.
  # Capping the source size bounds that, and so does this.
  @max_new_atoms 300

  @dispatch Macro.var(:swarm_dispatch__, nil)
  @name Macro.var(:swarm_name__, nil)
  @args Macro.var(:swarm_args__, nil)

  @doc """
  The binding names the compiled code reads: the callback's name and its
  argument list.
  """
  def bindings(callback, args), do: [swarm_callback__: callback, swarm_callback_args__: args]

  @doc "Compiles workflow `source` into sandbox-ready code."
  @spec compile(String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def compile(source) when is_binary(source) do
    with :ok <- check_size(source),
         {:ok, ast} <- parse(source),
         {:ok, clauses} <- collect_clauses(ast),
         :ok <- require_callbacks(clauses) do
      code = clauses |> build() |> Macro.to_string()

      case Swarm.Sandbox.check(code) do
        :ok -> {:ok, code}
        {:error, reason} -> {:error, "not allowed in a workflow: " <> to_message(reason)}
      end
    end
  end

  defp check_size(source) when byte_size(source) <= @max_bytes, do: :ok
  defp check_size(_source), do: {:error, "workflows are limited to #{@max_bytes} bytes"}

  defp parse(source) do
    before = :erlang.system_info(:atom_count)
    result = Code.string_to_quoted(source)

    cond do
      :erlang.system_info(:atom_count) - before > @max_new_atoms ->
        {:error, "too many new names in one workflow (the limit is #{@max_new_atoms})"}

      match?({:ok, _}, result) ->
        result

      true ->
        {:error, {_location, message, token}} = result
        {:error, "syntax error: #{to_message(message)}#{token}"}
    end
  end

  defp collect_clauses({:__block__, _, exprs}), do: collect_all(exprs)
  defp collect_clauses(expr), do: collect_all([expr])

  defp collect_all(exprs) do
    Enum.reduce_while(exprs, {:ok, []}, fn expr, {:ok, acc} ->
      case clause(expr) do
        {:ok, clause} -> {:cont, {:ok, [clause | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, clauses} -> {:ok, Enum.reverse(clauses)}
      error -> error
    end
  end

  defp clause({kind, _, [head, [do: body]]}) when kind in [:def, :defp] do
    {call, guard} =
      case head do
        {:when, _, [call, guard]} -> {call, guard}
        call -> {call, nil}
      end

    case call do
      {name, _, args} when is_atom(name) and (is_list(args) or is_nil(args)) ->
        args = args || []

        if Enum.any?(args, &match?({:\\, _, _}, &1)) do
          {:error, "default arguments (\\\\) aren't supported; add another clause instead"}
        else
          {:ok, %{kind: kind, name: name, args: args, guard: guard, body: body}}
        end

      _ ->
        {:error, "couldn't read a function head: #{Macro.to_string(head)}"}
    end
  end

  defp clause({kind, _, _}) when kind in [:def, :defp],
    do: {:error, "only `do` blocks are supported in functions (no rescue/after/else)"}

  defp clause(expr) do
    {:error,
     "a workflow is only def and defp clauses (no defmodule or other top-level code); " <>
       "found: #{expr |> Macro.to_string() |> String.slice(0, 80)}"}
  end

  defp require_callbacks(clauses) do
    defined = MapSet.new(clauses, &{&1.kind, &1.name, length(&1.args)})

    missing =
      for {name, arity} <- [init: 1, handle_output: 2],
          not MapSet.member?(defined, {:def, name, arity}),
          do: "#{name}/#{arity}"

    case missing do
      [] -> :ok
      missing -> {:error, "a workflow must define #{Enum.join(missing, " and ")} with def"}
    end
  end

  defp build(clauses) do
    locals = MapSet.new(clauses, &{&1.name, length(&1.args)})

    case_clauses =
      Enum.map(clauses, fn clause ->
        pattern = {clause.name, clause.args}
        head = if clause.guard, do: {:when, [], [pattern, clause.guard]}, else: pattern
        {:->, [], [[head], rewrite_calls(clause.body, locals)]}
      end) ++ [no_match_clause()]

    quote do
      unquote(@dispatch) = fn unquote(@name), unquote(@args), unquote(@dispatch) ->
        case {unquote(@name), unquote(@args)} do
          unquote(case_clauses)
        end
      end

      unquote(@dispatch).(swarm_callback__, swarm_callback_args__, unquote(@dispatch))
    end
  end

  defp no_match_clause do
    {:->, [],
     [
       [{@name, @args}],
       quote do
         raise "no clause of #{unquote(@name)}/#{length(unquote(@args))} matches #{inspect(unquote(@args), limit: 8, printable_limit: 200)}"
       end
     ]}
  end

  # Expands pipes first, so `x |> helper()` becomes `helper(x)`, then sends
  # every call to a local function through the dispatcher.
  defp rewrite_calls(ast, locals) do
    ast
    |> Macro.postwalk(fn
      {:|>, _, [left, {call, meta, args}]} when is_list(args) -> {call, meta, [left | args]}
      node -> node
    end)
    |> Macro.prewalk(fn
      {name, meta, args} = node when is_atom(name) and is_list(args) ->
        if MapSet.member?(locals, {name, length(args)}) do
          {{:., meta, [@dispatch]}, meta, [name, args, @dispatch]}
        else
          node
        end

      node ->
        node
    end)
  end

  defp to_message(message) when is_binary(message), do: message
  defp to_message({prefix, suffix}), do: "#{prefix}#{suffix}"
  defp to_message(other), do: inspect(other)
end
