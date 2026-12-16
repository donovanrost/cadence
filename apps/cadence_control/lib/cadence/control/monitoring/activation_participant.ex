defmodule Cadence.Control.Monitoring.ActivationParticipant do
  @moduledoc """
  Telemetry & monitoring's part in a configuration apply
  (`Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant`): the limit definition and
  monitoring policy kinds, the derived telemetry point kind, the packet-input resync, the decommutation hook and the decommutation
  contribution to a spacecraft's configuration review (`review_contribution/3`).

    * `on_apply(:configurations_compiled)`, inside the apply's transaction: re-points the packet
      inputs of the spacecraft whose configuration revisions the apply derived (`ctx` carries the
      `:mission`, the derived `:rows` and the per-catalog inputs the apply loaded).
    * `after_activation(:converged)`, once the runtime applied the generation (in a change-set
      apply and in an activation execution): records that the decommutation binding set applied.
      `applied` carries the `:binding_set`, the `:applied` metadata (`{:fleet, entries}` or the
      activation's metadata) and `:fetch_active`, control's lookup of the active activation.
  """

  @behaviour Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant

  alias Cadence.Management.PacketBindingInputs
  alias Cadence.Management.TelemetryDecom

  @impl true
  def key, do: :telemetry

  @impl true
  def config_kinds do
    [
      # App configuration through change sets (DECISIONS #77): derived telemetry points ...
      {Cadence.Management.DerivedTelemetryKind, :entity},
      # ... and limit definitions (DECISIONS #77, stage 2).
      {Cadence.Control.Monitoring.ConfigKinds.LimitDefinition, :entity},
      # The monitoring lane (ADR-020 P3, #451): a mission's limits and alarm rules.
      {Cadence.Control.Monitoring.ConfigKinds.MonitoringPolicy, :entity}
    ]
  end

  @impl true
  def on_apply(:configurations_compiled, _org, _mission, _delta, %{
        mission: mission,
        rows: rows,
        inputs_by_catalog: inputs_by_catalog
      }),
      do: PacketBindingInputs.resync_packet_inputs(mission, rows, inputs_by_catalog)

  def on_apply(_stage, _org, _mission, _delta, _ctx), do: :ok

  @impl true
  def after_activation(_org, _mission, %{
        stage: :converged,
        binding_set: binding_set,
        applied: applied,
        fetch_active: fetch_active
      }),
      do: TelemetryDecom.activation_applied(binding_set, applied, fetch_active)

  def after_activation(_org, _mission, _applied), do: :ok

  @impl true
  def review_contribution(org, mission, review),
    do: TelemetryDecom.review_contribution(org, mission, review)
end
