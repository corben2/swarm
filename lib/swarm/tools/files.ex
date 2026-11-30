defmodule Swarm.Tools.Files do
  @moduledoc """
  Read-only access to the session's project. Paths are relative to the
  project root, which comes from the agent's context, never from the model.
  """

  use Sluice.AI.Tool

  @max_bytes 100_000
  @skip ~w(.git _build deps node_modules .elixir_ls)

  @tool description: "List the project's files, or those under a directory.",
        params: [
          dir: [type: :string, doc: "Directory relative to the project root. Default: all."]
        ]
  def list(args, context) do
    root = root!(context)
    base = resolve!(root, Map.get(args, "dir") || ".")

    base
    |> Path.join("**")
    |> Path.wildcard(match_dot: true)
    |> Enum.filter(&File.regular?/1)
    |> Enum.map(&Path.relative_to(&1, root))
    |> Enum.reject(fn path -> path |> Path.split() |> Enum.any?(&(&1 in @skip)) end)
    |> Enum.sort()
  end

  @tool description: "Read a file in the project. Files over 100 KB are cut off.",
        params: [path: [type: :string, required: true, doc: "Path relative to the project root"]]
  def read(%{"path" => path}, context) do
    root = root!(context)
    full = resolve!(root, path)

    case File.open(full, [:read, :binary], &IO.binread(&1, @max_bytes)) do
      {:ok, data} when is_binary(data) -> data
      {:ok, :eof} -> ""
      {:error, reason} -> {:error, "can't read #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp root!(context) do
    case Map.get(context, :files_root) do
      nil -> raise ArgumentError, "this agent wasn't given a project"
      root -> Path.expand(root)
    end
  end

  # Keeps every path inside the root, so `../` can't reach the rest of the disk.
  defp resolve!(root, path) do
    full = Path.expand(path, root)

    if full == root or String.starts_with?(full, root <> "/") do
      full
    else
      raise ArgumentError, "#{path} is outside the project"
    end
  end
end
