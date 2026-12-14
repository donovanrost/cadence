defmodule Cadence.Boundary.ModulesTest do
  use ExUnit.Case, async: true

  alias Cadence.Boundary.Modules

  @moduletag :tmp_dir

  test "a module that is on the code path but not loaded yet is loaded, then probed", %{
    tmp_dir: dir
  } do
    module = Module.concat(__MODULE__, "Unloaded#{System.unique_integer([:positive])}")

    [{^module, beam}] =
      Code.compile_string("defmodule #{inspect(module)} do\n def optional(_), do: :ok\nend")

    File.write!(Path.join(dir, "#{module}.beam"), beam)
    :code.purge(module)
    :code.delete(module)
    :code.purge(module)
    true = Code.append_path(dir)
    on_exit(fn -> Code.delete_path(dir) end)

    refute :erlang.module_loaded(module)
    # The bare probe is the bug: it answers false for a module that exists but is not loaded.
    refute function_exported?(module, :optional, 1)

    assert Modules.exports?(module, :optional, 1)
    refute Modules.exports?(module, :missing, 1)
  end

  test "a module that does not exist exports nothing" do
    refute Modules.exports?(Cadence.Boundary.NoSuchModule, :anything, 0)
  end
end
