defmodule Cadence.Contacts.ArchiveQuarantineAttention do
  @moduledoc """
  The `archive_quarantine` source of the mission attention read (DECISIONS #88, ux U49): archive
  entries a pass sent that can never be indexed. Their telemetry was still stored; their raw
  records weren't archived. One item per (realized contact, error code). An operator retries
  them once the cause is fixed (synchronous) or discards them with a reason. No acknowledge.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  import Ecto.Query

  alias Cadence.Attention.Issues.Contracts.Action
  alias Cadence.Attention.Issues.Contracts.Issue
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Contacts.AttentionIssue
  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.MissionRuntime.Protocol, as: DataProtocol
  alias Cadence.Platform.Repo

  @source "archive_quarantine"
  @conflict "quarantined"
  @epoch ~U[1970-01-01 00:00:00Z]

  @impl true
  def source, do: @source

  @impl true
  def actions,
    do: [
      %Action{name: :retry},
      %Action{name: :resolve, input: :reason}
    ]

  @impl true
  def issues(%Query{} = query),
    do: AttentionIssue.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @impl true
  def issue(%Query{} = query, id) do
    with {:ok, {contact_id, code}} <- DataProtocol.parse_quarantine_item_id(id),
         %{} = item <- open_item(query.organization_id, query.mission_id, contact_id, code) do
      AttentionIssue.present(__MODULE__, item, query)
    else
      _none -> nil
    end
  end

  # Discard: the entries left the quarantine, unarchived.
  @impl true
  def outcome(:resolve, %Query{} = query, %Issue{fields: %{item: item}}, %{
        actor: actor,
        note: note
      }),
      do: {:ok, present(query, resolved_item(item, "discarded", actor, note))}

  # Retry: the item is resolved (`retried`) when nothing still fails; otherwise it is the open item
  # with its `last_retry`.
  def outcome(:retry, %Query{} = query, %Issue{fields: %{item: before}}, result) do
    %{actor: actor, indexed: indexed, still_failing: still, contact_id: contact_id, code: code} =
      result

    item =
      open_item(query.organization_id, query.mission_id, contact_id, code) ||
        resolved_item(before, "retried", actor, nil)

    {:ok, present(query, item), %{indexed: indexed, still_failing: still}}
  end

  defp present(query, item), do: AttentionIssue.present(__MODULE__, item, query)

  # #88: nothing is lost, so nothing is due (ux U49: P2, after anything due).
  def rank(_item, _now), do: {2, :caution, nil}

  @impl true
  def pass_attached?, do: true

  @spec items(binary(), binary()) :: [map()]
  def items(org, mission) do
    mission
    |> DataProtocol.quarantine_rows()
    |> Enum.group_by(&{&1.realized_contact_id, &1.error_code})
    |> Enum.map(fn {_key, rows} -> item(org, mission, rows) end)
    |> Enum.sort_by(&(&1.raised_at || @epoch), DateTime)
  end

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(_org, mission) do
    # One per (contact, code), as `items/2` groups them; naming the contact and booking of each
    # (a read per group) is for the row, not the count.
    groups =
      mission
      |> DataProtocol.quarantine_rows()
      |> MapSet.new(&{&1.realized_contact_id, &1.error_code})

    %{open: MapSet.size(groups), acknowledged: 0}
  end

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(_org, mission, %DateTime{} = since) do
    for resolution <- DataProtocol.quarantine_resolutions_since(mission, since) do
      %{
        id: resolution.item_id,
        source: @source,
        conflict: @conflict,
        realized_contact_id: resolution.realized_contact_id,
        spacecraft_id: resolution.spacecraft_id,
        error_code: resolution.error_code,
        counts: resolution.counts,
        resolved_by: resolution.actor,
        action: resolution.action,
        resolved_at: resolution.resolved_at,
        note: resolution.note
      }
    end
  end

  @doc """
  The open item of one (realized contact, error code), or nil when nothing is quarantined for it.
  """
  @spec open_item(binary(), binary(), binary(), term()) :: map() | nil
  def open_item(org, mission, contact_id, code) do
    case DataProtocol.quarantine_item_rows(mission, contact_id, code) do
      [] -> nil
      rows -> item(org, mission, rows)
    end
  end

  @doc "The item an operator's `action` (`discarded`, `retried`) closed, by `actor`."
  @spec resolved_item(map(), String.t(), map(), String.t() | nil) :: map()
  def resolved_item(item, action, actor, note) do
    Map.merge(item, %{
      state: "resolved",
      resolution: %{
        action: action,
        actor: actor,
        at: DateTime.utc_now(),
        note: note,
        provider_reference: nil
      }
    })
  end

  defp item(org, mission, [first | _] = rows) do
    counts = DataProtocol.quarantine_counts(rows)
    contact = contact(org, mission, first.realized_contact_id)

    %{
      id: DataProtocol.quarantine_item_id(first.realized_contact_id, first.error_code),
      source: @source,
      conflict: @conflict,
      state: "open",
      raised_at: rows |> Enum.map(& &1.first_seen_at) |> Enum.min(DateTime),
      last_seen_at: rows |> Enum.map(& &1.last_seen_at) |> Enum.max(DateTime),
      expires_at: DataProtocol.quarantine_expires_at(rows),
      acknowledged_by: nil,
      resolution: nil,
      spacecraft_id: Enum.find_value(rows, & &1.spacecraft_id),
      realized_contact_id: first.realized_contact_id,
      contact_id: contact && contact.scheduled_contact_id,
      error_code: first.error_code,
      error: Enum.find_value(rows, & &1.error),
      counts: counts,
      stored_without_archive: Map.take(counts, [:frames, :packets]),
      first_received_at: span(rows, &Enum.min/2),
      last_received_at: span(rows, &Enum.max/2),
      actions: ["retry", "discard"],
      last_retry: last_retry(rows)
    }
    |> Map.merge(pass(contact, reservation(org, mission, contact)))
  end

  # The pass the entries came from, for the row's title and its Contacts-block placement: the
  # booking when there is one, else the hand-started contact's own station and start.
  defp pass(nil, _reservation), do: pass_fields(nil, nil, nil, nil, nil)

  defp pass(%RealizedContact{}, %{} = reservation) do
    pass_fields(
      reservation.provider_reservation_id,
      ground_station_ref(reservation),
      reservation.provider_id,
      reservation.starts_at,
      reservation.ends_at
    )
  end

  defp pass(%RealizedContact{} = contact, nil),
    do: pass_fields(nil, contact.metadata["ground_station_ref"], nil, contact.realized_at, nil)

  defp pass_fields(reservation_id, station, provider_id, starts_at, ends_at) do
    %{
      provider_reservation_id: reservation_id,
      ground_station_ref: station,
      provider_id: provider_id,
      starts_at: starts_at,
      ends_at: ends_at
    }
  end

  defp reservation(_org, _mission, %RealizedContact{scheduled_contact_id: id} = _contact)
       when not is_binary(id),
       do: nil

  defp reservation(org, mission, %RealizedContact{scheduled_contact_id: id}) do
    from(row in ProviderReservationRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          row.scheduled_contact_id == ^id,
      limit: 1
    )
    |> Repo.one()
    |> case do
      nil -> nil
      row -> ProviderReservationRow.to_domain(row)
    end
  end

  defp reservation(_org, _mission, nil), do: nil

  defp ground_station_ref(reservation) do
    Enum.find_value(
      [reservation.provider_confirmed_snapshot_document, reservation.request_document],
      &(is_map(&1) && &1["ground_station_ref"])
    )
  end

  defp span(rows, pick) do
    case for(%{receipt_time: %DateTime{} = at} <- rows, do: at) do
      [] -> nil
      times -> pick.(times, DateTime)
    end
  end

  defp last_retry(rows) do
    rows
    |> Enum.map(& &1.last_retry)
    |> Enum.reject(&is_nil/1)
    |> Enum.max_by(& &1["at"], fn -> nil end)
    |> case do
      nil -> nil
      retry -> %{by: retry["by"], at: timestamp(retry["at"]), indexed: retry["indexed"]}
    end
  end

  defp contact(_org, _mission, nil), do: nil

  defp contact(org, mission, id) do
    case Schedule.fetch_realized_contact(org, mission, id) do
      {:ok, %RealizedContact{} = contact} -> contact
      _missing -> nil
    end
  end

  defp timestamp(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, datetime, _offset} -> datetime
      _error -> nil
    end
  end

  defp timestamp(_at), do: nil
end
