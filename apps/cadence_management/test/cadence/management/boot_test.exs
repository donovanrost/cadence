# planes:home management
defmodule Cadence.Management.BootTest do
  @moduledoc """
  Management boots with Platform and the areas beneath it (Fleet, with the Mission runtime) and
  starts nothing of its own (DEC-ORCH-25.5).

  `mix test` in this app starts only what the app declares. `:cadence_management` has no `mod:`,
  so the supervision trees running are those of the areas it depends on: `Application.started_applications/0`
  holds `:cadence_platform`, `:cadence_mission_runtime`, `:cadence_fleet` and `:cadence_management`,
  none of the apps beside or above, and no `Cadence.Management.*` process is registered.
  """

  use ExUnit.Case, async: false

  alias Cadence.TestSupport.NotRunning

  @other_apps ~w(cadence_data cadence_control cadence_reads cadence cadence_web)a

  test "the Management app is loaded after Platform, with no app beside or above it" do
    started = Enum.map(Application.started_applications(), &elem(&1, 0))

    assert :cadence_platform in started
    assert :cadence_management in started
    assert Enum.filter(@other_apps, &(&1 in started)) == []

    declared = Application.spec(:cadence_management, :applications)
    assert :cadence_platform in declared
    assert Enum.filter(@other_apps, &(&1 in declared)) == []
  end

  test "the Management app has no application callback and starts no process" do
    assert Application.spec(:cadence_management, :mod) in [nil, []]
    assert is_pid(Process.whereis(Cadence.Platform.Supervisor))

    NotRunning.assert_not_running([
      "Cadence.Management.Supervisor",
      "Cadence.Control.Supervisor",
      "Cadence.Workspace.Supervisor",
      "Cadence.Workspace.Dashboards.Supervisor"
    ])

    # What Management uses at run time is Platform's: the throttle and the confirmed-pair cache.
    for name <- [
          Cadence.Platform.Accounts.AttemptLimit,
          Cadence.Platform.Auth.MissionOrganizationCache
        ] do
      assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
    end

    # No registered process is named under Cadence.Management.
    owned =
      Enum.filter(Process.registered(), fn name ->
        name |> Atom.to_string() |> String.starts_with?("Elixir.Cadence.Management.")
      end)

    assert owned == []
  end
end
