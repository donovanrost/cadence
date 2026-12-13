defmodule Cadence.Reads.ScidMismatchAttention do
  @moduledoc """
  The `contact_scid_mismatch` source of the mission attention read (ux U81 §2, DECISIONS #102):
  a settled pass where MOST of its TM frames carried another SCID (`ScidMismatch.most?/1`, the
  same rule as the `contact_scid_mismatch` event), so they were refused and made no telemetry.
  One item per contact, P2 caution (the pass is over).

  Reads the contact's settlement key (`metadata["settlement"]["scid_mismatch"]`). Lifecycle:
  open from settle; Mark as seen (`acknowledge/3`) RESOLVES it at once (action `seen`, the
  acknowledger) and is kept OUTSIDE the settlement (`metadata["scid_mismatch_ack"]`) so a
  re-settle can't wipe it; never seen, it retires 7 days after settle (action `retired`, by the
  system). So nothing is ever acknowledged-but-open (`counts.acknowledged` is 0).

  Candidates are the mission's contacts realized in the window (the `realized_at` index; a pass
  settles within its settlement deadline of its end), filtered on the settlement key.
  """

  import Ecto.Query

  alias Cadence.Control.Contacts
  alias Cadence.Control.Contacts.ContactStore.RealizedContactRow
  alias Cadence.Control.Contacts.Contracts.RealizedContact
  alias Cadence.Control.Contacts.Store.ProviderReservationRow
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Repo

  @source "contact_scid_mismatch"
  # Realized this long before a settle can still be in the window: the retire period plus slack
  # for long passes and the settlement deadline.
  @lookback_slack_s 2 * 86_400

  def source, do: @source

  @spec items(binary(), binary()) :: [map()]
  def items(org, mission) do
    now = DateTime.utc_now()
    contacts = open_contacts(org, mission, now)
    reservations = reservations(org, mission, contacts)

    contacts
    |> Enum.map(&item(&1, Map.get(reservations, &1.scheduled_contact_id)))
    |> Enum.sort_by(& &1.raised_at, DateTime)
  end

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  def counts(org, mission),
    do: %{open: length(open_contacts(org, mission, DateTime.utc_now())), acknowledged: 0}

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  def resolved_since(org, mission, %DateTime{} = since) do
    now = DateTime.utc_now()

    for contact <- candidates(org, mission, DateTime.add(since, -lookback_s(), :second)),
        {action, at, by} <- resolution(contact, now),
        DateTime.compare(at, since) != :lt do
      %{
        id: contact.realized_contact_id,
        source: @source,
        resolved_by: by,
        action: action,
        resolved_at: at
      }
    end
  end

  @doc """
  Marks the pass as seen: resolves the item at once (ux U81 §2). Returns the item with state
  `resolved` and its resolution (action `seen`, the acknowledger), as the other sources do. Not
  open (seen, retired, or never raised): `{:error, :attention_item_not_found}`.
  """
  @spec acknowledge(Scope.t(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def acknowledge(%Scope{} = scope, mission, id) do
    with {:ok, %{contact: updated, actor: actor, at: now}} <-
           Contacts.acknowledge_scid_mismatch(scope, mission, id) do
      reservations = reservations(scope.organization_id, mission, [updated])

      {:ok,
       updated
       |> item(Map.get(reservations, updated.scheduled_contact_id))
       |> Map.merge(%{
         state: "resolved",
         resolution: %{
           action: "seen",
           actor: actor,
           at: now,
           note: nil,
           provider_reference: nil
         }
       })}
    end
  end

  @doc "Not an operator action for this source."
  @spec resolve(Scope.t(), binary(), binary(), String.t()) :: {:error, :attention_item_not_found}
  def resolve(_scope, _mission, _id, _action), do: {:error, :attention_item_not_found}

  @doc "Not an operator action for this source: the pass is over."
  @spec retry(Scope.t(), binary(), binary()) :: {:error, :attention_item_not_found}
  def retry(_scope, _mission, _id), do: {:error, :attention_item_not_found}

  defp resolution(contact, now) do
    case Contacts.scid_mismatch_lifecycle(contact, now) do
      %{acknowledgement: {at, by}} ->
        [{"seen", at, by}]

      %{retires_at: %DateTime{} = retires} ->
        if DateTime.compare(now, retires) != :lt, do: [{"retired", retires, system()}], else: []

      %{retires_at: nil} ->
        []
    end
  end

  defp lookback_s, do: Contacts.scid_mismatch_retire_after_s() + @lookback_slack_s

  defp system, do: %{"kind" => "system"}

  defp open?(contact, now), do: Contacts.scid_mismatch_lifecycle(contact, now).open?

  defp raised?(contact), do: Contacts.scid_mismatch_raised?(contact)

  defp open_contacts(org, mission, now) do
    org
    |> candidates(mission, DateTime.add(now, -lookback_s(), :second))
    |> Enum.filter(&open?(&1, now))
  end

  # The mission's contacts realized since `from` whose settlement raised the item.
  defp candidates(org, mission, %DateTime{} = from) do
    from(row in RealizedContactRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and row.realized_at >= ^from and
          fragment("? -> 'value' -> 'settlement' -> 'scid_mismatch' IS NOT NULL", row.metadata)
    )
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
    |> Enum.filter(&raised?/1)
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
    entries = Contacts.scid_mismatch_entries(contact)
    lifecycle = Contacts.scid_mismatch_lifecycle(contact, DateTime.utc_now())

    %{
      id: contact.realized_contact_id,
      source: @source,
      conflict: nil,
      state: "open",
      realized_contact_id: contact.realized_contact_id,
      contact_id: contact.scheduled_contact_id,
      provider_reservation_id: reservation && reservation.provider_reservation_id,
      ground_station_ref: ground_station_ref(reservation, entries),
      spacecraft_id: Enum.find_value(entries, & &1["spacecraft_id"]),
      starts_at: contact.realized_at,
      raised_at: lifecycle.settled_at,
      retires_at: lifecycle.retires_at,
      scid_mismatch: entries,
      acknowledged_by: nil,
      resolution: nil
    }
  end

  defp ground_station_ref(reservation, entries) do
    from_booking =
      reservation &&
        Enum.find_value(
          [reservation.provider_confirmed_snapshot_document, reservation.request_document],
          &(is_map(&1) && &1["ground_station_ref"])
        )

    from_booking || Enum.find_value(entries, & &1["ground_station_ref"])
  end
end
