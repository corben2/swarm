defmodule Swarm.Tools.FilesTest do
  use ExUnit.Case, async: true

  alias Swarm.Tools.Files

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "lib"))
    File.write!(Path.join(dir, "lib/app.ex"), "defmodule App, do: nil")
    File.write!(Path.join(dir, "README.md"), "# App")
    File.mkdir_p!(Path.join(dir, "_build"))
    File.write!(Path.join(dir, "_build/junk"), "skip me")
    %{context: %{files_root: dir}}
  end

  test "lists project files, skipping build output", %{context: context} do
    assert Files.list(%{}, context) == ["README.md", "lib/app.ex"]
    assert Files.list(%{"dir" => "lib"}, context) == ["lib/app.ex"]
  end

  test "reads files", %{context: context} do
    assert Files.read(%{"path" => "lib/app.ex"}, context) == "defmodule App, do: nil"
    assert {:error, "can't read nope: " <> _} = Files.read(%{"path" => "nope"}, context)
  end

  test "refuses paths outside the project", %{context: context} do
    assert_raise ArgumentError, ~r/outside the project/, fn ->
      Files.read(%{"path" => "../../etc/passwd"}, context)
    end

    assert_raise ArgumentError, ~r/outside the project/, fn ->
      Files.list(%{"dir" => "/"}, context)
    end
  end

  test "needs a project in its context" do
    assert_raise ArgumentError, ~r/wasn't given a project/, fn -> Files.list(%{}, %{}) end
  end
end
