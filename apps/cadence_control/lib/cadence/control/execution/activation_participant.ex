defmodule Cadence.Control.Execution.ActivationParticipant do
  @moduledoc """
  Contacts' part in a configuration apply
  (`Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant`). It contributes no kinds.

  - `after_activation(:committed)` kicks the contact scheduler when the apply's impacts include
    `:contacts` (a transport, station or route changed), before the kinds announce their changes.
  - `uses/4` answers what contacts holds against a transport or station (passes still booked
    ahead, contacts open now) and against an archived spacecraft (its reservations).
  """

  @behaviour Cadence.Management.ActivationParticipants.Contracts.ActivationParticipant

  alias Cadence.Control.Execution.ConfigUses
  alias Cadence.Control.Schedule.Scheduler

  @impl true
  def key, do: :contacts

  @impl true
  def config_kinds, do: []

  @impl true
  def after_activation(_org, mission, %{stage: :committed, impacts: impacts}) do
    if :contacts in impacts, do: Scheduler.notify_contact_changed(mission)
    :ok
  end

  def after_activation(_org, _mission, _applied), do: :ok

  @impl true
  def uses(org, mission, {:transport, ids}, _opts),
    do: ConfigUses.transport_uses(org, mission, ids)

  def uses(org, mission, {:ground_station, ids}, _opts),
    do: ConfigUses.station_uses(org, mission, ids)

  def uses(org, mission, {:spacecraft, ids}, _opts),
    do: ConfigUses.spacecraft_uses(org, mission, ids)

  def uses(_org, _mission, _subject, _opts), do: %{}
end
