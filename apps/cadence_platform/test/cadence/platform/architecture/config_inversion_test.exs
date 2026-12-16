defmodule Cadence.Platform.Architecture.ConfigInversionTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.ConfigInversion

  @reader "Cadence.Fleet.ChangeSets.Preview"
  @impl_module "Cadence.Commanding.Configuration.Generation"
  @behaviour_module "Cadence.Fleet.ChangeSets.Contracts.GenerationBuilder"

  defp file(module, layer),
    do: %{path: "lib/#{module}.ex", module: module, layer: layer, feature: nil}

  defp files do
    [
      file(@reader, :area),
      file(@impl_module, :area),
      file(@behaviour_module, :area),
      file("Cadence.Platform.Shared.Port", :platform)
    ]
  end

  defp values(config) do
    ConfigInversion.config_values([config])
  end

  defp read_source(path) do
    if path == "lib/#{@reader}.ex",
      do: "def m, do: Application.get_env(:cadence, :configuration_generation)"
  end

  # The areas' direction (the area matrix in the Mix task): Fleet may not name a Commanding module.
  defp allowed?(_file, impl), do: impl.module != @impl_module

  defp run(config, described) do
    ConfigInversion.findings(
      files(),
      values(config),
      &read_source/1,
      &Map.get(described, &1),
      &allowed?/2
    )
  end

  defp documented(layer_module, key) when is_atom(key),
    do: documented(layer_module, {:cadence, key})

  defp documented(layer_module, key),
    do: %{
      layer_module => %{
        doc: "Port.\n\n#{ConfigInversion.marker(key)}\n\nMore.",
        callbacks?: true
      }
    }

  @config "config :cadence, :configuration_generation, Cadence.Commanding.Configuration.Generation"

  test "config values come from both config forms" do
    result =
      values("""
      import Config
      config :cadence, :a, X.Y
      config :cadence, b: [mod: P.Q, other: [R.S]]
      """)

    assert result[{:cadence, :a}] == ["X.Y"]
    assert Enum.sort(result[{:cadence, :b}]) == ["P.Q", "R.S"]
  end

  test "an area naming a downstream area's module without a documented behaviour fails" do
    assert [%{kind: :config_inversion, sink_module: @impl_module} = finding] = run(@config, %{})
    assert finding.label =~ "Inversion (DEC-SP-4): config :cadence, :configuration_generation"
  end

  test "a behaviour in the reader's area with the moduledoc line passes" do
    assert [] == run(@config, documented(@behaviour_module, :configuration_generation))
  end

  test "a behaviour in Platform also passes (a key two layers read)" do
    assert [] ==
             run(@config, documented("Cadence.Platform.Shared.Port", :configuration_generation))
  end

  test "a moduledoc for another key, or a module without callbacks, does not count" do
    assert [_] = run(@config, documented(@behaviour_module, :some_other_key))

    described = %{
      @behaviour_module => %{
        doc: ConfigInversion.marker({:cadence, :configuration_generation}),
        callbacks?: false
      }
    }

    assert [_] = run(@config, described)
  end

  test "a key that names a module in an allowed direction needs nothing" do
    config = "config :cadence, :configuration_generation, Cadence.Platform.Shared.Port"
    assert [] == run(config, %{})
  end
end
