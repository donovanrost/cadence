# planes:home control
# Needs Commanding, which is Control.Commanding until E10 extracts it.
defmodule Cadence.Fleet.Configuration.ParticipantsOrderTest do
  @moduledoc """
  The change-set kinds' order is now the activation participants' phases and registration order
  (ADR-026 S1a). Finalize and the HOLDs ran in the order of one global list before; this pins that
  they still run in exactly that order, and that a kind's impact is a key the composition knows.
  """
  use Cadence.UnitCase, async: true

  alias Cadence.Fleet.ChangeSets.Kinds
  alias Cadence.Fleet.Spacecraft.ConfigKinds, as: Spacecraft
  alias Cadence.GroundNetwork.Comms.ConfigKinds, as: Comms

  test "finalize runs the source endpoints kind, then the derived routes" do
    assert for(kind <- Kinds.all(), function_exported?(kind, :finalize, 3), do: kind) == [
             Cadence.Fleet.SourceEndpoints.ConfigKind,
             Comms.SpacecraftRoutes
           ]
  end

  test "the HOLDs run entity kinds first, then the derived checks, as the one list did" do
    assert for(kind <- Kinds.all(), function_exported?(kind, :holds, 3), do: kind) == [
             Spacecraft.Spacecraft,
             Cadence.Telemetry.DerivedTelemetryKind,
             Cadence.Telemetry.Monitoring.ConfigKinds.LimitDefinition,
             Cadence.Telemetry.Monitoring.ConfigKinds.MonitoringPolicy,
             Comms.FramingCompatibility,
             Spacecraft.CatalogCompatibility,
             Spacecraft.SwitchCompatibility,
             Spacecraft.ApidCompatibility
           ]
  end

  test "every kind of the composition is registered once" do
    kinds = Kinds.all()
    assert kinds == Enum.uniq(kinds)
    assert length(kinds) == 15
  end

  test "an impact is :none, :generation or a key a participant reacts to" do
    known = [:none, :generation, :contacts]

    for kind <- Kinds.all(), action <- [:create, :update, :delete] do
      impact =
        try do
          kind.runtime_impact(action, %{}, %{})
        rescue
          FunctionClauseError -> :none
        end

      assert impact in known, "#{inspect(kind)} #{action}: #{inspect(impact)}"
    end
  end
end
