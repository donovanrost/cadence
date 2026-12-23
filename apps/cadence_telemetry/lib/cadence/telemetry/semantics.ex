defmodule Cadence.Telemetry.Semantics do
  @moduledoc """
  The data plane's boundary for the semantic runtime's persisted alarm states: the live
  monitoring alarms each parameter's evaluation leaves behind, and retiring the rules a generation
  drops.

  The alarm level table and the threshold limit table are
  `Cadence.Telemetry.Semantics.Contracts.AlarmLevel` and `.ThresholdLimits`. The alarm list's page
  reads are `Cadence.Telemetry.AlarmList.StatePage`.
  """

  alias Cadence.Telemetry.Semantics.Observations
  alias Cadence.Telemetry.Semantics.Observations.FleetAlarms

  @doc "Retires the rules a generation dropped: clears their live alarms and episodes."
  @spec retire_rules(
          binary(),
          binary(),
          [map()],
          binary(),
          DateTime.t(),
          pos_integer()
        ) :: {:ok, %{episodes: non_neg_integer(), states: non_neg_integer()}} | {:error, term()}
  def retire_rules(organization_id, mission_id, groups, ref, at, generation),
    do: Observations.retire_rules(organization_id, mission_id, groups, ref, at, generation)

  @doc "One spacecraft's latest live alarm states."
  @spec list_alarm_states_for_spacecraft(binary(), binary(), binary()) :: [struct()]
  def list_alarm_states_for_spacecraft(organization_id, mission_id, spacecraft_id),
    do: Observations.list_for_spacecraft(organization_id, mission_id, spacecraft_id)

  @doc "The alarm level of each parameter of one spacecraft that has a state."
  @spec alarm_levels_for_spacecraft(binary(), binary(), binary()) :: %{
          binary() => :critical | :caution | :nominal
        }
  def alarm_levels_for_spacecraft(organization_id, mission_id, spacecraft_id),
    do: Observations.levels_for_spacecraft(organization_id, mission_id, spacecraft_id)

  @doc "Per spacecraft, its worst active live alarm and how many are active: one statement."
  @spec fleet_alarms(binary(), binary()) :: %{binary() => FleetAlarms.alarm()}
  def fleet_alarms(organization_id, mission_id), do: FleetAlarms.load(organization_id, mission_id)

  @doc "The newest receipt of each of `spacecraft_ids` with an active alarm (`id => time`): one statement."
  @spec alarm_receipts(binary(), binary(), [binary()]) :: %{binary() => DateTime.t()}
  def alarm_receipts(organization_id, mission_id, spacecraft_ids),
    do: FleetAlarms.last_received(organization_id, mission_id, spacecraft_ids)

  @doc "How many of the mission's active spacecraft are among `heard_ids` or have an alarm receipt: one statement."
  @spec heard_count(binary(), binary(), [binary()]) :: non_neg_integer()
  def heard_count(organization_id, mission_id, heard_ids),
    do: FleetAlarms.heard_count(organization_id, mission_id, heard_ids)
end
