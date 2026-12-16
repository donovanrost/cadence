defmodule Cadence.Telemetry.Monitoring.ActivationParticipantTest do
  @moduledoc """
  Telemetry's activation participant: its kinds, and the stages it ignores (the resync and the
  decommutation hook with real data are covered by the apply, activation and packet-input suites).
  """
  use Cadence.UnitCase, async: true

  alias Cadence.Fleet.ActivationParticipants.Contracts.FleetDelta
  alias Cadence.Telemetry.Monitoring.ActivationParticipant

  test "it is registered as :telemetry and lists the derived point and the two monitoring kinds" do
    assert ActivationParticipant.key() == :telemetry

    assert ActivationParticipant.config_kinds() == [
             {Cadence.Telemetry.DerivedTelemetryKind, :entity},
             {Cadence.Telemetry.Monitoring.ConfigKinds.LimitDefinition, :entity},
             {Cadence.Telemetry.Monitoring.ConfigKinds.MonitoringPolicy, :entity}
           ]
  end

  test "it does nothing at the stages it has no part in" do
    assert :ok = ActivationParticipant.on_apply(:before_activation, "o", "m", %FleetDelta{}, %{})

    for stage <- [:committed, :announced] do
      assert :ok = ActivationParticipant.after_activation("o", "m", %{stage: stage, impacts: []})
    end
  end

  test "an apply that derived no configuration rows resyncs nothing" do
    ctx = %{mission: %{}, rows: [], inputs_by_catalog: %{}}

    assert :ok =
             ActivationParticipant.on_apply(
               :configurations_compiled,
               "o",
               "m",
               %FleetDelta{},
               ctx
             )
  end

  test "a spacecraft whose telemetry is off contributes nothing to its review" do
    review = %{
      spacecraft_id: "spacecraft_1",
      configuration_version: 1,
      catalog_revision_id: "catalog_revision_1",
      document: %{"telemetry_enabled" => false},
      telemetry: nil
    }

    assert {:ok, %{capability_instances: [], rules: []}} =
             ActivationParticipant.review_contribution("o", "m", review)
  end
end
