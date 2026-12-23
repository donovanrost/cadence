defmodule Cadence.Contacts.ContactSettlementAttention do
  @moduledoc """
  The `contact_settlement` source of the mission attention read (DECISIONS #71, ux U37): an
  ended contact whose telemetry is still in its on-disk journal, not yet stored
  (`settlement.state` `"unsettled"`). Conflict `unsettled`; `reason` is `settle_deadline` or
  `settle_failed`, and `failure_kind` groups same-cause items.

  Derived from the durable settlement. The journal is never pruned past its processing cursor,
  so the item has no expiry (`expires_at` nil, always P2). Cadence retries by itself (`retry`
  `"automatic"`): the item resolves (`resolved_by` kind `system`, action `replayed`) when
  replaying the journal settles the contact.

  With the ingress journal off, an unsettled backlog was only in memory and is gone
  (`backlog.lost`). Nothing can replay it, so only an operator closes that item: `acknowledge/3`
  (ux U37 "Mark as seen"; director 2026-11-12), recorded with who and when. It is the only
  operator action; acknowledging a recoverable item, and `resolve/4`, are not found.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  import Ecto.Query

  alias Cadence.Attention.Issues.Contracts.Action
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Contacts.AttentionIssue
  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.Schedule.ContactStore.RealizedContactRow
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo

  @source "contact_settlement"
  @epoch ~U[1970-01-01 00:00:00Z]

  @impl true
  def source, do: @source

  @impl true
  def actions,
    do: [
      %Action{name: :acknowledge},
      %Action{name: :retry}
    ]

  @impl true
  def issues(%Query{} = query),
    do: AttentionIssue.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @impl true
  def outcome(:acknowledge, %Query{} = query, _before, %{contact: contact, actor: actor, at: at}),
    do: {:ok, AttentionIssue.present(__MODULE__, resolved_item(contact, actor, at), query)}

  def outcome(:retry, %Query{} = query, _before, %RealizedContact{} = updated),
    do: {:ok, present_open(query, updated)}

  # Retry before the replay gave up: the open item says what is still happening.
  @impl true
  def error(:retry, %Query{} = query, {:retry_not_manual, %RealizedContact{} = contact}),
    do: {:retry_not_manual, present_open(query, contact)}

  def error(_action, _query, reason), do: reason

  defp present_open(query, contact),
    do:
      AttentionIssue.present(
        __MODULE__,
        open_item(query.organization_id, query.mission_id, contact),
        query
      )

  # The pass is over: never P1. Due at the next attempt Cadence will make (future); a settlement
  # handed to an operator is due at its last attempt (past), so those rank first (ux U37).
  def rank(%{retry: "manual"} = item, _now),
    do: {2, :caution, Map.get(item, :last_attempt_at) || item.raised_at}

  def rank(item, _now), do: {2, :caution, Map.get(item, :next_attempt_at) || item.starts_at}

  @impl true
  def pass_attached?, do: true

  @impl true
  def pass_issues_for(%Query{} = query, %{scheduled_contact_ids: contact_ids}),
    do:
      AttentionIssue.build(
        __MODULE__,
        items(query.organization_id, query.mission_id, contact_ids),
        query
      )

  @doc """
  The open items of the mission, or, given `contact_ids`, of those scheduled contacts only (the
  pass read, `pass_issues_for/2`: a keyed read, not the mission's open set).
  """
  @spec items(binary(), binary(), [binary()] | :all) :: [map()]
  def items(org, mission, contact_ids \\ :all)
  def items(_org, _mission, []), do: []

  def items(org, mission, contact_ids) do
    contacts =
      org
      |> open_query(mission)
      |> keyed(contact_ids)
      |> Repo.all()
      |> Enum.map(&RealizedContactRow.to_domain/1)

    reservations = reservations(org, mission, contacts)

    contacts
    |> Enum.map(&item(&1, Map.get(reservations, &1.scheduled_contact_id)))
    |> Enum.sort_by(&(&1.raised_at || @epoch), DateTime)
  end

  defp keyed(query, :all), do: query
  defp keyed(query, ids), do: where(query, [row], row.scheduled_contact_id in ^ids)

  @doc """
  The open item for one pass's booking (`provider_reservation_id`), or nil: what the Contacts
  drawer shows for that pass (U37), the same map `items/2` builds for it. Two keyed reads, the
  booking and its open unsettled contact (`limit 1`), not the mission's open items nor the
  action queue (#847).
  """
  @spec for_reservation(binary(), binary(), binary()) :: map() | nil
  def for_reservation(org, mission, reservation_id) do
    with %ProviderReservationRow{scheduled_contact_id: contact_id} = booking
         when is_binary(contact_id) <-
           Repo.one(
             from(row in ProviderReservationRow,
               where:
                 row.organization_id == ^org and row.mission_id == ^mission and
                   row.provider_reservation_id == ^reservation_id
             )
           ),
         %RealizedContactRow{} = contact <-
           org
           |> open_query(mission)
           |> where([row], row.scheduled_contact_id == ^contact_id)
           |> limit(1)
           |> Repo.one() do
      item(RealizedContactRow.to_domain(contact), ProviderReservationRow.to_domain(booking))
    else
      _none -> nil
    end
  end

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(org, mission, %DateTime{} = since) do
    replayed =
      for {id, settlement} <- replayed_since(org, mission, since),
          replayed_at = timestamp(settlement["replayed_at"]),
          replayed_at != nil and DateTime.compare(replayed_at, since) != :lt do
        %{
          id: id,
          source: @source,
          resolved_by: %{"kind" => "system"},
          action: "replayed",
          resolved_at: replayed_at
        }
      end

    acknowledged =
      for {id, settlement} <- unsettled_settlements(org, mission),
          at = timestamp(settlement["acknowledged_at"]),
          at != nil and DateTime.compare(at, since) != :lt do
        %{
          id: id,
          source: @source,
          resolved_by: settlement["acknowledged_by"],
          action: "acknowledged",
          resolved_at: at
        }
      end

    replayed ++ acknowledged
  end

  @doc """
  The resolved item of a lost settlement an operator marked as seen (control wrote it, from
  `AttentionActions.acknowledge_lost_settlement/3`).
  """
  @spec resolved_item(RealizedContact.t(), map(), DateTime.t()) :: map()
  def resolved_item(%RealizedContact{} = updated, actor, %DateTime{} = at) do
    updated
    |> item(nil)
    |> Map.merge(%{
      state: "resolved",
      acknowledged_by: actor,
      resolution: %{
        action: "acknowledged",
        actor: actor,
        at: at,
        note: nil,
        provider_reference: nil
      }
    })
  end

  @doc """
  The open item of a contact, with its booking: what a settlement retry answers with
  (`AttentionActions.retry_settlement/3`, and the item a refused retry hands back).
  """
  @spec open_item(binary(), binary(), RealizedContact.t()) :: map()
  def open_item(org, mission, %RealizedContact{} = contact),
    do:
      item(contact, Map.get(reservations(org, mission, [contact]), contact.scheduled_contact_id))

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(org, mission) do
    open =
      org
      |> open_query(mission)
      |> select([row], count(row.realized_contact_id))
      |> Repo.one()

    %{open: open, acknowledged: 0}
  end

  defp open_query(org, mission) do
    org
    |> unsettled_query(mission)
    |> where(
      [row],
      fragment("? -> 'value' -> 'settlement' -> 'acknowledged_at' IS NULL", row.metadata)
    )
  end

  # The contacts whose replay settled them in the last stretch: the `replayed_at` index is keyed
  # by the stamp's first 19 characters (to the second), so the read is the replays since `since`,
  # not every settled contact (QA-2212). The exact comparison is the caller's.
  defp replayed_since(org, mission, %DateTime{} = since) do
    from_second = Calendar.strftime(since, "%Y-%m-%dT%H:%M:%S")

    from(row in RealizedContactRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          fragment("(? -> 'value' -> 'settlement' ->> 'replayed_at') IS NOT NULL", row.metadata) and
          fragment("left(? -> 'value' -> 'settlement' ->> 'replayed_at', 19)", row.metadata) >=
            ^from_second and
          fragment("(? -> 'value' -> 'settlement' ->> 'state') = 'settled'", row.metadata),
      select: {row.realized_contact_id, row.metadata}
    )
    |> Repo.all()
    |> Enum.map(fn {id, metadata} -> {id, settlement(metadata)} end)
  end

  # Operator-acknowledged lost settlements stay `unsettled`; they are the exceptions, read by the
  # partial index on that state.
  defp unsettled_settlements(org, mission) do
    from(row in unsettled_query(org, mission),
      where:
        fragment("? -> 'value' -> 'settlement' -> 'acknowledged_at' IS NOT NULL", row.metadata),
      select: {row.realized_contact_id, row.metadata}
    )
    |> Repo.all()
    |> Enum.map(fn {id, metadata} -> {id, settlement(metadata)} end)
  end

  defp settlement(metadata), do: JsonDocument.unwrap_value(metadata)["settlement"] || %{}

  defp unsettled_query(org, mission) do
    from(row in RealizedContactRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          fragment("(? -> 'value' -> 'settlement' ->> 'state') = 'unsettled'", row.metadata)
    )
  end

  defp reservations(_org, _mission, []), do: %{}

  defp reservations(org, mission, contacts) do
    ids = contacts |> Enum.map(& &1.scheduled_contact_id) |> Enum.reject(&is_nil/1)

    from(row in ProviderReservationRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          row.scheduled_contact_id in ^ids
    )
    |> Repo.all()
    |> Enum.map(&ProviderReservationRow.to_domain/1)
    |> Map.new(&{&1.scheduled_contact_id, &1})
  end

  defp item(%RealizedContact{} = contact, reservation) do
    settlement = contact.metadata["settlement"] || %{}

    %{
      id: contact.realized_contact_id,
      source: @source,
      conflict: "unsettled",
      state: "open",
      reason: settlement["reason"],
      failure_kind: settlement["failure_kind"],
      failure_message: settlement["failure_message"],
      contact_id: contact.scheduled_contact_id,
      realized_contact_id: contact.realized_contact_id,
      raised_at: timestamp(settlement["unsettled_at"]),
      deadline_at: timestamp(settlement["deadline_at"]),
      journal: settlement["journal"] || "enabled",
      backlog: backlog(settlement["backlog"] || %{}),
      expires_at: nil,
      # Replay (#71 follow-up): attempts so far, automatic until 6 fail, then manual.
      retry: settlement["retry"] || "automatic",
      attempts: settlement["attempts"] || 0,
      next_attempt_at: timestamp(settlement["next_attempt_at"]),
      last_attempt_at: timestamp(settlement["last_attempt_at"]),
      first_failure_kind: first_failure_kind(settlement),
      acknowledged_by: nil,
      provider_message: nil,
      resolution: nil
    }
    |> Map.merge(pass(reservation))
  end

  defp first_failure_kind(%{"first_failure_kind" => first, "failure_kind" => latest})
       when first != latest,
       do: first

  defp first_failure_kind(_settlement), do: nil

  defp backlog(backlog) do
    %{
      entries: Map.get(backlog, "entries", 0),
      bytes: Map.get(backlog, "bytes", 0),
      journals: Map.get(backlog, "journals", 0),
      queued: Map.get(backlog, "queued", 0),
      lost: Map.get(backlog, "lost", false)
    }
  end

  # The pass the contact realized, from its booking; nil fields for a contact without one.
  defp pass(nil) do
    %{
      spacecraft_id: nil,
      provider_reservation_id: nil,
      ground_station_ref: nil,
      provider_id: nil,
      starts_at: nil,
      ends_at: nil
    }
  end

  defp pass(reservation) do
    %{
      spacecraft_id: reservation.spacecraft_id,
      provider_reservation_id: reservation.provider_reservation_id,
      ground_station_ref: ground_station_ref(reservation),
      provider_id: reservation.provider_id,
      starts_at: reservation.starts_at,
      ends_at: reservation.ends_at
    }
  end

  defp ground_station_ref(reservation) do
    Enum.find_value(
      [reservation.provider_confirmed_snapshot_document, reservation.request_document],
      &(is_map(&1) && &1["ground_station_ref"])
    )
  end

  defp timestamp(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, datetime, _offset} -> datetime
      _error -> nil
    end
  end

  defp timestamp(_at), do: nil
end
