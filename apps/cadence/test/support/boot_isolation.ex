defmodule Cadence.BootIsolation do
  @moduledoc """
  Boots layers one by one, without the application, for the per-layer boot-isolation suites
  (`plane_test/<layer>`) and for tests that run on a chosen set of layers.

  ADR-025 section 2 fixes what a layer may depend on: Platform alone; Management and Data with
  Platform; Control with Platform, Management and Data; Reads with all of them. A boot test starts
  exactly that set and asserts no other layer's supervisor came up.

  Only valid when the application is not started, which is how `mix test.planes` runs
  (`CADENCE_TEST_PLANE` set, `--no-start`). `plane_mode?/0` says which mode this is.
  """

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [start_supervised!: 1]

  @layers [:platform, :management, :data, :control, :reads]

  # Layer => the registered supervisors it owns.
  @supervisors %{
    platform: [Cadence.Platform.Supervisor],
    # Management owns no process: Platform's throttle and cache serve it.
    management: [],
    data: [Cadence.Data.Runtime.Supervisor],
    control: [Cadence.Control.Supervisor],
    reads: [Cadence.Reads.Supervisor, Cadence.Reads.Dashboards.Supervisor]
  }

  @doc "The layers, in dependency order."
  @spec layers() :: [atom()]
  def layers, do: @layers

  @doc "The registered supervisors a layer owns (none for Management)."
  @spec supervisors(atom()) :: [atom()]
  def supervisors(layer), do: Map.fetch!(@supervisors, layer)

  @doc "True when the suite runs with the application not started (`mix test.planes`)."
  @spec plane_mode?() :: boolean()
  def plane_mode?, do: System.get_env("CADENCE_TEST_PLANE") not in [nil, ""]

  @doc """
  Starts the runtime dependencies of `:cadence` (never `:cadence` itself) and checks that no layer
  supervisor is already running.
  """
  @spec boot_dependencies!() :: :ok
  def boot_dependencies! do
    for app <- Application.spec(:cadence, :applications) -- [:cadence] do
      {:ok, _started} = Application.ensure_all_started(app)
    end

    assert_not_running(@layers)
  end

  @doc "Starts the supervisors of `layers`, in dependency order, under the test's supervisor."
  @spec start_layers!([atom()]) :: :ok
  def start_layers!(layers) when is_list(layers) do
    for layer <- @layers, layer in layers, name <- Map.fetch!(@supervisors, layer) do
      pid = start_supervised!(name)
      assert Process.whereis(name) == pid
    end

    :ok
  end

  @doc "Asserts every supervisor of the given layers is running."
  @spec assert_running([atom()]) :: :ok
  def assert_running(layers) do
    for layer <- layers, name <- Map.fetch!(@supervisors, layer) do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} (#{layer}) is not running"
    end

    :ok
  end

  @doc "Asserts no supervisor of the given layers is running."
  @spec assert_not_running([atom()]) :: :ok
  def assert_not_running(layers) do
    for layer <- layers, name <- Map.fetch!(@supervisors, layer) do
      assert Process.whereis(name) == nil, "#{inspect(name)} (#{layer}) started, it must not have"
    end

    :ok
  end

  @doc "Names of a supervisor's children, sorted."
  @spec child_ids(atom() | pid()) :: [term()]
  def child_ids(supervisor) do
    supervisor |> Supervisor.which_children() |> Enum.map(&elem(&1, 0)) |> Enum.sort()
  end
end
