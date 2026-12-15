defmodule Cadence.Control.Monitoring.ActivationParticipant do
  @moduledoc """
  Telemetry & monitoring's part in a configuration apply
  (`Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant`): the limit definition and
  monitoring policy kinds (the derived telemetry kind is listed by fleet's participant until S1c).

  S1c moves `LimitDefinitionKind` and `MonitoringPolicyKind` into this feature, and adds the decom
  hook (`after_activation(:converged)`) and the packet-input resync
  (`on_apply(:configurations_compiled)`).
  """

  @behaviour Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant

  @impl true
  def key, do: :telemetry

  @impl true
  def config_kinds do
    [
      # ... and limit definitions (DECISIONS #77, stage 2).
      {Cadence.Control.Monitoring.ConfigKinds.LimitDefinition, :entity},
      # The monitoring lane (ADR-020 P3, #451): a mission's limits and alarm rules.
      {Cadence.Control.Monitoring.ConfigKinds.MonitoringPolicy, :entity}
    ]
  end
end
