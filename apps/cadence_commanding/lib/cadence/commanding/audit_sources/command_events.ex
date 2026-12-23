defmodule Cadence.Commanding.AuditSources.CommandEvents do
  @moduledoc """
  The audit's `commanding` entries (director 11-15, ux U59), from records commanding already
  keeps (`Commanding.Groups.AuditRecords`); nothing is written for the audit.

    * A command group is one entry per decision (submitted or resent, GO, GO excluding, NO-GO,
      sent back, aborted, released on a contact, HOLD acknowledged, a member canceled by an
      operator), targeted `{kind: "command_group", id, label}`, never one row per member.
    * Cadence's own cancels of a group's members fold to one entry per group and reason, by
      the actor Cadence (`kind: "service"`).

  Bounded by `since` in SQL; one grouped read of every record kind over all the missions
  (`CommandGroupViews.AuditRecords`), and one read each for the lookups a line needs.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Commanding.AuditSources.CommandLines, as: Lines
  alias Cadence.Commanding.CommandGroupViews.AuditRecords
  alias Cadence.Contacts.Schedule
  alias Cadence.Fleet.Directory
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.GroundStations.Contracts.StationRefs

  @kind "commanding"

  @impl true
  def entries_since(org, {:missions, mission_ids}, since) do
    records = AuditRecords.records(org, mission_ids, %{from: since, to: nil})
    ctx = context(org, mission_ids, records)
    resent = resent(records, org)

    (Enum.map(records.group_events, &group_event(&1, ctx, resent)) ++
       Enum.map(records.group_cancels, &group_cancel(&1, ctx)))
    |> Enum.reject(&is_nil(&1.at))
  end

  def entries_since(_org, :organization, _since), do: []

  # What the lines name besides the records themselves, each read once for every mission: the
  # spacecraft behind an endpoint, the member a group event canceled, the contact a release went
  # into and its station. Read only when a record asks.
  defp context(org, missions, records) do
    members = payload_ids(records.group_events, "member_canceled", "command_request_id")
    released = payload_ids(records.group_events, "released_on_contact", "realized_contact_id")
    contacts = Schedule.fetch_realized_contacts_in(org, missions, released)

    %{
      names:
        if(names?(records),
          do: Directory.active_spacecraft_names_by_endpoint(org, missions),
          else: %{}
        ),
      requests: AuditRecords.requests_by_id(org, missions, members),
      contacts: contacts,
      stations: stations(org, contacts)
    }
  end

  defp payload_ids(events, kind, key) do
    for %{kind: k, payload: payload} <- events,
        to_string(k) == kind,
        is_binary(id = (payload || %{})[key]),
        uniq: true,
        do: id
  end

  defp stations(_org, contacts) when map_size(contacts) == 0, do: %{}

  defp stations(org, contacts) do
    missions = contacts |> Map.keys() |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    GroundStations.station_ref_indexes(org, missions)
  end

  # -- groups -------------------------------------------------------------------------------

  defp group_event(%{kind: kind} = event, ctx, resent) do
    group = event.group
    payload = event.payload || %{}

    {line, reason} =
      case to_string(kind) do
        "submitted" ->
          {Lines.submitted(event, group, Map.get(resent, event.command_group_id)), nil}

        decided when decided in ~w(approved approved_with_exclusions rejected sent_back) ->
          {Lines.decision(decided, payload, group), payload["note"]}

        "aborted" ->
          {Lines.aborted(payload, group), payload["reason"]}

        "released_on_contact" ->
          {Lines.released(payload, group, contact(ctx, event, payload["realized_contact_id"])),
           nil}

        "hold_acknowledged" ->
          {Lines.hold_acknowledged(payload, group), payload["note"]}

        "member_canceled" ->
          {member_canceled(ctx, event, payload, group), payload["reason"]}
      end

    entry(event.at, actor(event.actor), line, group_target(event.command_group_id, group),
      id: "command_group_event:" <> event.id,
      mission_id: event.mission_id,
      reason: reason
    )
  end

  defp member_canceled(ctx, event, payload, group) do
    case Map.fetch(ctx.requests, {event.mission_id, payload["command_request_id"]}) do
      {:ok, request} ->
        Lines.member_canceled(
          command_name(request),
          name(ctx, event.mission_id, request.source_endpoint_ref),
          group
        )

      :error ->
        Lines.member_canceled("a command", nil, group)
    end
  end

  defp name(ctx, mission_id, endpoint), do: Map.get(ctx.names, {mission_id, endpoint})

  defp group_cancel(row, ctx) do
    archived =
      row.endpoints
      |> List.wrap()
      |> Enum.map(&name(ctx, row.mission_id, &1))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    line = Lines.group_canceled(row.count, row.reason, archived, row.group)

    entry(row.at, cadence(row.actor_id), line, group_target(row.command_group_id, row.group),
      id: "command_group_cancel:#{row.command_group_id}:#{row.reason}",
      mission_id: row.mission_id
    )
  end

  # Resent groups: when the original was sent back, and its title.
  defp resent(%{group_events: events}, org) do
    originals =
      for %{kind: kind, group: %{sent_back_from: from}} <- events,
          to_string(kind) == "submitted" and is_binary(from),
          uniq: true,
          do: from

    summaries = AuditRecords.groups(org, originals)
    times = AuditRecords.sent_back_at(originals)

    for %{kind: kind, command_group_id: id, group: %{sent_back_from: from}} <- events,
        to_string(kind) == "submitted" and is_binary(from),
        into: %{} do
      {id, %{at: Map.get(times, from), title: get_in(summaries, [from, :title])}}
    end
    |> Map.reject(fn {_id, resent} -> is_nil(resent.at) end)
  end

  defp contact(_ctx, _event, nil), do: nil

  defp contact(ctx, event, realized_contact_id) do
    case Map.fetch(ctx.contacts, {event.mission_id, realized_contact_id}) do
      {:ok, contact} ->
        stations = Map.fetch!(ctx.stations, event.mission_id)
        station = StationRefs.resolve((contact.metadata || %{})["ground_station_ref"], stations)
        %{code: station.code, at: contact.realized_at}

      :error ->
        nil
    end
  end

  defp group_target(id, group),
    do: %{kind: "command_group", id: id, label: Lines.label(group)}

  # -- shared -------------------------------------------------------------------------------

  defp entry(at, actor, action, target, opts) do
    %{
      id: "#{@kind}:" <> Keyword.fetch!(opts, :id),
      at: at,
      actor: actor,
      kind: @kind,
      action: action,
      target: target,
      mission: nil,
      mission_id: Keyword.fetch!(opts, :mission_id),
      reason: Keyword.get(opts, :reason)
    }
  end

  defp cadence(id), do: %{kind: "service", id: id, name: "Cadence"}

  defp actor(%{"actor_kind" => kind} = doc),
    do: %{kind: kind, id: doc["user_id"] || doc["id"], name: doc["name"]}

  defp actor(%{"kind" => kind} = doc),
    do: %{kind: kind, id: doc["id"] || doc["user_id"], name: doc["name"] || doc["display_name"]}

  defp actor(_none), do: nil

  # Spacecraft names by uplink endpoint, loaded only when a line names one.
  defp names?(records) do
    Enum.any?(records.group_events, &(to_string(&1.kind) == "member_canceled")) or
      Enum.any?(records.group_cancels, &names_spacecraft?(&1.reason))
  end

  defp names_spacecraft?(reason),
    do: String.starts_with?(reason || "", ["spacecraft_archived", "commanding_disabled"])

  defp command_name(request),
    do: request.command_display_name || request.command_name || request.command_id
end
