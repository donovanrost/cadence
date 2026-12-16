defmodule Cadence.MissionRuntime.Engine.PluginsTest do
  use ExUnit.Case, async: false

  alias Cadence.MissionRuntime.Engine.Plugins

  defmodule FamiliesA do
    @moduledoc false
    def families, do: %{alpha: __MODULE__}
  end

  defmodule FamiliesB do
    @moduledoc false
    def families, do: %{alpha: __MODULE__}
  end

  defmodule NoFamilies do
    @moduledoc false
  end

  setup do
    original = Application.fetch_env!(:cadence_mission_runtime, :runtime_plugins)
    on_exit(fn -> Application.put_env(:cadence_mission_runtime, :runtime_plugins, original) end)
    :ok
  end

  test "the configured plug-ins provide every first-party family" do
    assert Plugins.families() |> Map.keys() |> Enum.sort() ==
             [
               :cfdp_receive,
               :definition_bound_telemetry,
               :heartbeat_monitor,
               :packet_counter,
               :uplink_gateway
             ]

    assert Plugins.families().uplink_gateway == Cadence.Commanding.Uplink.Runtime.UplinkGateway
  end

  test "families merge in configured order; a plug-in may provide none" do
    Application.put_env(:cadence_mission_runtime, :runtime_plugins, [NoFamilies, FamiliesA])
    assert Plugins.families() == %{alpha: FamiliesA}
    assert Plugins.all() == [NoFamilies, FamiliesA]
  end

  test "a family key provided twice raises" do
    Application.put_env(:cadence_mission_runtime, :runtime_plugins, [FamiliesA, FamiliesB])
    assert_raise ArgumentError, ~r/provided twice/, fn -> Plugins.families() end
  end

  test "a plug-in that is not a module raises" do
    Application.put_env(:cadence_mission_runtime, :runtime_plugins, [
      Cadence.MissionRuntime.NoSuchPlugin
    ])

    assert_raise ArgumentError, ~r/not a loaded module/, fn -> Plugins.all() end
  end
end
