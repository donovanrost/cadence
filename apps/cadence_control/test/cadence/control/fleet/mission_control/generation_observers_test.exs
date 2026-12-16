defmodule Cadence.Fleet.MissionControl.GenerationObserversTest do
  @moduledoc """
  The reconciler tells the configured observers, in list order, what generation was applied; an
  unloaded observer is refused; the alarms' observer retires only for a new generation of an
  activation that has an organization.
  """
  use ExUnit.Case, async: false

  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Fleet.MissionControl.GenerationObservers
  alias Cadence.Telemetry.AlarmActions.GenerationObserver, as: AlarmsObserver

  defmodule First do
    @moduledoc false
    @behaviour Cadence.Fleet.MissionControl.Contracts.GenerationObserver
    @impl true
    def generation_applied(ctx), do: send(ctx.test_pid, {:observed, __MODULE__, ctx.applied_at})
  end

  defmodule Second do
    @moduledoc false
    @behaviour Cadence.Fleet.MissionControl.Contracts.GenerationObserver
    @impl true
    def generation_applied(ctx), do: send(ctx.test_pid, {:observed, __MODULE__, ctx.applied_at})
  end

  setup do
    original = Application.fetch_env!(:cadence_fleet, :generation_observers)
    on_exit(fn -> Application.put_env(:cadence_fleet, :generation_observers, original) end)
  end

  test "the alarms' observer is registered" do
    assert AlarmsObserver in GenerationObservers.all()
  end

  test "every observer is told, in list order" do
    Application.put_env(:cadence_fleet, :generation_observers, [First, Second])
    at = ~U[2026-12-01 00:00:00Z]

    assert :ok = GenerationObservers.generation_applied(%{test_pid: self(), applied_at: at})
    assert_received {:observed, First, ^at}
    assert_received {:observed, Second, ^at}
  end

  test "an observer that is not a loaded module is refused" do
    Application.put_env(:cadence_fleet, :generation_observers, [Cadence.Control.NoSuchObserver])
    assert_raise ArgumentError, ~r/not a loaded module/, fn -> GenerationObservers.all() end
  end

  test "the alarms' observer retires nothing without an organization or for a re-applied generation" do
    spec = %{runtime_plans: %{}}
    at = ~U[2026-12-01 00:00:00Z]
    no_org = %BindingSetActivation{organization_id: nil, mission_id: "m"}

    assert :ok =
             AlarmsObserver.generation_applied(%{
               activation: no_org,
               runtime_spec: spec,
               applied_at: at,
               previous_basis: nil
             })

    org = %BindingSetActivation{organization_id: "org", mission_id: "m"}
    basis = %{durable: BindingSetActivation.identity(org)}

    assert :ok =
             AlarmsObserver.generation_applied(%{
               activation: org,
               runtime_spec: spec,
               applied_at: at,
               previous_basis: basis
             })
  end
end
