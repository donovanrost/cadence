defmodule Cadence.Control.Monitoring.ActivationParticipant do
  @moduledoc """
  Telemetry & monitoring's part in a configuration apply
  (`Cadence.Management.Configuration.Contracts.ActivationParticipant`): the derived telemetry,
  limit definition and monitoring policy kinds.

  S1c moves `LimitDefinitionKind` and `MonitoringPolicyKind` into this feature, and adds the decom
  hook (`after_activation(:converged)`) and the packet-input resync
  (`on_apply(:configurations_compiled)`).
  """

  @behaviour Cadence.Management.Configuration.Contracts.ActivationParticipant

  @impl true
  def key, do: :telemetry

  @impl true
  def config_kinds do
    [
      # App configuration through change sets (DECISIONS #77): derived telemetry points.
      {Cadence.Management.Governance.DerivedTelemetryKind, :entity},
      # ... and limit definitions (DECISIONS #77, stage 2).
      {Cadence.Control.Configuration.LimitDefinitionKind, :entity},
      # The monitoring lane (ADR-020 P3, #451): a mission's limits and alarm rules.
      {Cadence.Control.Configuration.MonitoringPolicyKind, :entity}
    ]
  end
end
