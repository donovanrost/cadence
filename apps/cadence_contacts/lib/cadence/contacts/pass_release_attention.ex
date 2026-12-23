defmodule Cadence.Contacts.PassReleaseAttention do
  @moduledoc """
  The `pass_release` source of the mission attention read: a pass Cadence tried to release
  (cancel at the provider) whose cancel failed, so it may still be booked
  (`ProviderReservations.cancel_failed/2`). Conflict `cancel_failed`. `reason` is the outcome:

  - `refused` / `not_sent`: the cancel didn't happen and the booking stands;
  - `unknown`: it may have; the reconciler settles the reservation.

  Derived from the reservation's durable `cancel_failure` marker, so there's nothing to
  acknowledge (like `uplink_blocked`). An item is open until the reservation is canceled or ends
  some other way, or the pass ends; then it resolves (`resolved_by` kind `system`).
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  import Ecto.Query

  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Contacts.AttentionIssue
  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Platform.Repo

  @source "pass_release"
  @ended ~w(canceled completed rejected failed abandoned_by_archive)a
  @ended_states Enum.map(@ended, &Atom.to_string/1)

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def issues(%Query{} = query),
    do: AttentionIssue.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @impl true
  def pass_attached?, do: true

  @impl true
  def pass_issues_for(%Query{} = query, %{reservation_ids: reservation_ids}),
    do:
      AttentionIssue.build(
        __MODULE__,
        items(query.organization_id, query.mission_id, reservation_ids),
        query
      )

  @doc """
  The open items of the mission, or, given `reservation_ids`, of those bookings only (the pass
  read, `pass_issues_for/2`).
  """
  @spec items(binary(), binary(), [binary()] | :all) :: [map()]
  def items(org, mission, reservation_ids \\ :all)
  def items(_org, _mission, []), do: []

  def items(org, mission, reservation_ids) do
    org
    |> open_cancels(mission, DateTime.utc_now())
    |> keyed(reservation_ids)
    |> Repo.all()
    |> Enum.map(&ProviderReservationRow.to_domain/1)
    |> Enum.sort_by(& &1.starts_at, DateTime)
    |> Enum.map(&item/1)
  end

  defp keyed(query, :all), do: query
  defp keyed(query, ids), do: where(query, [r], r.provider_reservation_id in ^ids)

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(org, mission, %DateTime{} = since) do
    now = DateTime.utc_now()

    for reservation <- closed_cancels(org, mission, since, now),
        {action, at} = resolution(reservation),
        DateTime.compare(at, since) != :lt do
      %{
        id: reservation.provider_reservation_id,
        source: @source,
        resolved_by: %{"kind" => "system"},
        action: action,
        resolved_at: at
      }
    end
  end

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(org, mission) do
    open =
      org
      |> open_cancels(mission, DateTime.utc_now())
      |> select([r], count(r.provider_reservation_id))
      |> Repo.one()

    %{open: open, acknowledged: 0}
  end

  # The reservations whose cancel failed (`provider_reservations_cancel_failure_idx`): the
  # failures, never the mission's bookings (QA-2212).
  defp failed_cancels(org, mission) do
    where(
      ProviderReservationRow,
      [r],
      r.organization_id == ^org and r.mission_id == ^mission and
        fragment("(? -> 'value' -> 'cancel_failure') IS NOT NULL", r.metadata)
    )
  end

  # Open: not ended, and the pass is not over.
  defp open_cancels(org, mission, now),
    do:
      where(
        failed_cancels(org, mission),
        [r],
        r.lifecycle_state not in ^@ended_states and r.ends_at > ^now
      )

  # Resolved in the stretch since `since`: ended some other way (its `updated_at` is the time) or
  # the pass ended (its `ends_at`). The exact comparison is the caller's.
  defp closed_cancels(org, mission, since, now) do
    org
    |> failed_cancels(mission)
    |> where(
      [r],
      (r.lifecycle_state in ^@ended_states and r.updated_at >= ^since) or
        (r.lifecycle_state not in ^@ended_states and r.ends_at <= ^now and r.ends_at >= ^since)
    )
    |> Repo.all()
    |> Enum.map(&ProviderReservationRow.to_domain/1)
  end

  # Stable times only: a canceled or otherwise ended reservation isn't reconciled again.
  defp resolution(%ProviderReservation{lifecycle_state: :canceled} = reservation),
    do: {"canceled", reservation.updated_at}

  defp resolution(%ProviderReservation{lifecycle_state: state} = reservation)
       when state in @ended,
       do: {"booking ended", reservation.updated_at}

  defp resolution(%ProviderReservation{} = reservation), do: {"pass ended", reservation.ends_at}

  defp item(%ProviderReservation{} = reservation) do
    failure = (reservation.metadata || %{})["cancel_failure"] || %{}

    %{
      id: reservation.provider_reservation_id,
      source: @source,
      conflict: "cancel_failed",
      state: "open",
      reason: failure["outcome"],
      outcome: failure["outcome"],
      provider_reason: failure["reason"],
      provider_message: provider_message(failure["reason"]),
      spacecraft_id: reservation.spacecraft_id,
      contact_id: reservation.scheduled_contact_id,
      provider_reservation_id: reservation.provider_reservation_id,
      provider_contact_ref: reservation.provider_contact_ref,
      ground_station_ref: ground_station_ref(reservation),
      provider_id: reservation.provider_id,
      starts_at: reservation.starts_at,
      ends_at: reservation.ends_at,
      raised_at: raised_at(failure["recorded_at"])
    }
  end

  defp provider_message(%{"detail" => detail}) when is_binary(detail), do: detail
  defp provider_message(reason) when is_binary(reason), do: reason
  defp provider_message(nil), do: nil
  defp provider_message(reason), do: inspect(reason)

  defp raised_at(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, datetime, _offset} -> datetime
      _error -> nil
    end
  end

  defp raised_at(_at), do: nil

  defp ground_station_ref(reservation) do
    Enum.find_value(
      [reservation.provider_confirmed_snapshot_document, reservation.request_document],
      &(is_map(&1) && &1["ground_station_ref"])
    )
  end
end
