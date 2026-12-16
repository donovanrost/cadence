defmodule Cadence.MissionRuntime.MissionRecords do
  @moduledoc """
  The records a mission's runtime persisted, read back whole for the mission event log: the
  combined downlink records and their diagnostics, and the managed capabilities' action requests.

  Each is one store read of a mission's rows. The runtime writes them through its own persistence;
  the value types are `Cadence.MissionRuntime.Engine.Contracts.*` and `Cadence.MissionRuntime.Engine.Contracts.*`.
  """

  alias Cadence.MissionRuntime.Engine.Contracts.{CombinedDownlinkRecord, DownlinkDiagnostic}
  alias Cadence.MissionRuntime.Engine.Contracts.ManagedActionRequest
  alias Cadence.MissionRuntime.Engine.{DownlinkRecords, ManagedRecords, TransportRecords}

  @doc "The mission's combined downlink records."
  @spec combined_downlink_records(binary()) :: [CombinedDownlinkRecord.t()]
  def combined_downlink_records(mission_id), do: DownlinkRecords.list_combined(mission_id)

  @doc "The mission's downlink diagnostics."
  @spec downlink_diagnostics(binary()) :: [DownlinkDiagnostic.t()]
  def downlink_diagnostics(mission_id), do: DownlinkRecords.list_diagnostics(mission_id)

  @doc "The mission's managed-capability action requests."
  @spec managed_action_requests(binary()) :: [ManagedActionRequest.t()]
  def managed_action_requests(mission_id), do: ManagedRecords.list_action_requests(mission_id)

  @doc """
  The transport action requests `ids` of one command request, as verifier evidence: `%{action_request_id,
  command_release_attempt_id, action_kind, signal_phase, requested_at}` each.
  """
  @spec transport_action_requests(binary(), binary(), binary(), [binary()]) :: [map()]
  def transport_action_requests(organization_id, mission_id, command_request_id, ids),
    do:
      TransportRecords.action_request_evidence(
        organization_id,
        mission_id,
        command_request_id,
        ids
      )

  @doc """
  The transport capability records `ids` of a mission, as verifier evidence: `%{transport_record_id,
  event_kind, family_key, metadata, recorded_at}` each.
  """
  @spec transport_capability_records(binary(), binary(), [binary()]) :: [map()]
  def transport_capability_records(organization_id, mission_id, ids),
    do: TransportRecords.capability_record_evidence(organization_id, mission_id, ids)
end
