defmodule Cadence.Contacts.Bookings.BookingResolutions do
  @moduledoc """
  The ledger of operators' resolutions of unconfirmed bookings (DECISIONS #53) and the conflicts a
  later provider answer can raise against one (#54). Contact planning decides the resolution
  (`Cadence.ContactPlanning.Planner.UnconfirmedBookings`) and records it here with `record/3`;
  this module keeps what follows from the provider's side.

  Later provider answers are checked by `provider_answered/1` (from `ProviderReservations`):
  an answer that contradicts an attestation, a late confirmation of a pass marked not booked,
  or a failed cancel raises a conflict on the resolution row; nothing is re-booked silently. An
  open conflict is acknowledged or resolved by hand with `acknowledge_conflict/3` and
  `resolve_conflict/4`.
  """

  import Ecto.Query
  require Logger

  alias Cadence.Boundary.Ids
  alias Cadence.Contacts.Bookings.BookingResolutions.Row
  alias Cadence.Contacts.Bookings.Contracts.{BookingResolution, ProviderReservation}
  alias Cadence.Contacts.Bookings.{LateUplink, ProviderReservations}
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates

  @marker "operator_resolution"
  @materialized ~w(confirmed active completed)a
  @dead ~w(rejected failed canceled)a
  @live_conflicts ~w(open acknowledged)

  @doc "The reservation metadata key that marks an operator resolution."
  def marker, do: @marker

  ## Provider answers after a resolution

  @doc """
  Called after a provider status is applied to a reservation. Only reservations carrying an
  operator resolution are checked. Never fails the caller.
  """
  @spec provider_answered(ProviderReservation.t()) :: :ok
  def provider_answered(%ProviderReservation{metadata: %{@marker => _}} = reservation) do
    case latest(reservation) do
      nil -> :ok
      row -> react(row, reservation)
    end
  rescue
    error ->
      Logger.warning("booking resolution check failed: #{Exception.message(error)}")
      :ok
  end

  def provider_answered(_reservation), do: :ok

  @doc """
  Called when a provider answer couldn't be applied because the reservation is already
  terminal, e.g. a confirmation of a booking Cadence canceled after 'Mark not booked'.
  """
  @spec provider_answer_refused(binary(), binary(), binary(), atom()) :: :ok
  def provider_answer_refused(org, mission, reservation_id, requested_state) do
    with true <- requested_state in @materialized,
         {:ok, %ProviderReservation{metadata: %{@marker => _}} = reservation} <-
           ProviderReservations.fetch(org, mission, reservation_id),
         %Row{outcome: "not_booked"} = row <- latest(reservation) do
      raise_conflict(row, "late_confirmation", %{
        "provider_state" => Atom.to_string(requested_state),
        "provider_message" => "provider confirmed a booking Cadence canceled"
      })
    end

    :ok
  rescue
    error ->
      Logger.warning("booking resolution check failed: #{Exception.message(error)}")
      :ok
  end

  ## The ledger, for the plan side

  @doc """
  Records an operator's resolution of the unconfirmed booking behind plan execution item `item`
  (a map with the item's ids). `attrs`: `:action` (`:booked | :not_booked`), `:outcome`, `:note`,
  `:provider_reference`, `:actor`, `:provider_answer`. An item is resolved once.
  """
  @spec record(map(), ProviderReservation.t(), map()) ::
          {:ok, BookingResolution.t()} | {:error, term()}
  def record(item, %ProviderReservation{} = reservation, attrs) do
    row_attrs = %{
      organization_id: item.organization_id,
      mission_id: item.mission_id,
      contact_plan_id: item.contact_plan_id,
      contact_plan_version: item.contact_plan_version,
      contact_plan_execution_item_id: item.contact_plan_execution_item_id,
      provider_reservation_id: reservation.provider_reservation_id,
      provider_contact_ref: reservation.provider_contact_ref,
      scheduled_contact_id: reservation.scheduled_contact_id,
      spacecraft_id: reservation.spacecraft_id,
      ground_station_ref: station_ref(reservation),
      provider_id: reservation.provider_id,
      starts_at: reservation.starts_at,
      ends_at: reservation.ends_at,
      action: Atom.to_string(attrs.action),
      outcome: attrs.outcome,
      provider_reference: attrs.provider_reference,
      note: attrs.note,
      actor_document: attrs.actor,
      provider_answer_document: attrs.provider_answer
    }

    row_attrs
    |> Map.put(:booking_resolution_id, Ids.new("booking_resolution"))
    |> Row.changeset()
    |> Repo.insert()
    |> case do
      {:ok, row} ->
        {:ok, to_contract(row)}

      {:error, %Ecto.Changeset{errors: [contact_plan_execution_item_id: _]}} ->
        {:error, {:booking_already_resolved, nil}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "The resolution recorded for a plan execution item, if any."
  @spec for_item(binary()) :: BookingResolution.t() | nil
  def for_item(item_id) do
    case Repo.get_by(Row, contact_plan_execution_item_id: item_id) do
      nil -> nil
      row -> to_contract(row)
    end
  end

  @doc """
  Records what the provider cancel answered after 'Mark not booked': a failed cancel raises the
  `cancel_failed` conflict on the resolution. Returns the resolution as it now stands.
  """
  @spec record_cancel_result(binary(), {:ok, term()} | {:error, term()} | term()) ::
          BookingResolution.t()
  def record_cancel_result(resolution_id, canceled) do
    row = Repo.get!(Row, resolution_id)

    case canceled do
      {:ok, _booking} ->
        to_contract(row)

      error ->
        {:ok, row} =
          row
          |> Row.conflict_changeset(
            "cancel_failed",
            %{"provider_message" => inspect(error_reason(error))},
            DateTime.utc_now()
          )
          |> Repo.update()

        to_contract(row)
    end
  end

  defp error_reason({:error, _reservation, reason}), do: reason
  defp error_reason({:error, reason}), do: reason
  defp error_reason(other), do: other

  defp to_contract(%Row{} = row) do
    %BookingResolution{
      booking_resolution_id: row.booking_resolution_id,
      action: row.action,
      outcome: row.outcome,
      provider_answer_document: row.provider_answer_document,
      provider_reference: row.provider_reference,
      note: row.note,
      actor_document: row.actor_document,
      conflict: row.conflict,
      conflict_state: row.conflict_state,
      inserted_at: row.inserted_at
    }
  end

  defp station_ref(%ProviderReservation{} = reservation) do
    Enum.find_value(
      [
        reservation.provider_confirmed_snapshot_document,
        reservation.requested_snapshot_document,
        reservation.request_document
      ],
      &(is_map(&1) && &1["ground_station_ref"])
    )
  end

  ## Reacting to provider answers

  defp latest(reservation) do
    Row
    |> where(
      [r],
      r.organization_id == ^reservation.organization_id and
        r.mission_id == ^reservation.mission_id and
        r.provider_reservation_id == ^reservation.provider_reservation_id
    )
    |> order_by([r], desc: r.inserted_at)
    |> limit(1)
    |> Repo.one()
  end

  defp react(%Row{outcome: "attested"} = row, %{lifecycle_state: state} = r) when state in @dead,
    do: raise_conflict(row, "contradicts_attestation", answer(r))

  defp react(%Row{outcome: "attested"} = row, %{lifecycle_state: state} = r)
       when state in @materialized do
    # #55: the provider's own confirmation may bring the uplink leg; revise before AOS.
    uplink =
      case LateUplink.revise(r) do
        {:ok, result} -> Atom.to_string(result)
        {:error, reason} -> "error: " <> inspect(reason)
      end

    close(row, r, Atom.to_string(state), %{"uplink" => uplink})
  end

  defp react(%Row{outcome: "not_booked"} = row, %{lifecycle_state: state} = r)
       when state in @materialized,
       do: raise_conflict(row, "late_confirmation", answer(r))

  defp react(
         %Row{outcome: "not_booked", conflict: "cancel_failed"} = row,
         %{lifecycle_state: :canceled} = r
       ),
       do: close(row, r, "canceled")

  defp react(_row, _reservation), do: :ok

  defp answer(reservation) do
    %{
      "provider_state" => Atom.to_string(reservation.lifecycle_state),
      "provider_message" => provider_message(reservation)
    }
  end

  defp provider_message(reservation) do
    snapshot = reservation.provider_confirmed_snapshot_document || %{}
    error = reservation.last_error_document || %{}

    snapshot["status_reason"] || error["detail"] || error["message"] ||
      reservation.provider_status
  end

  defp raise_conflict(row, conflict, document) do
    {:ok, _row} =
      row |> Row.conflict_changeset(conflict, document, DateTime.utc_now()) |> Repo.update()

    changed(row.organization_id, row.mission_id)
  end

  # A provider answer that agrees with the resolution closes an open conflict, or just
  # records the answer.
  defp close(row, reservation, action, extra \\ %{}) do
    attrs =
      if row.conflict_state in ["open", "acknowledged"],
        do: %{
          conflict_state: "resolved",
          conflict_resolved_at: DateTime.utc_now(),
          conflict_resolved_by: %{"kind" => "provider", "id" => reservation.provider_id},
          conflict_resolution_action: action
        },
        else: %{}

    {:ok, _row} =
      row
      |> Row.state_changeset(
        Map.put(attrs, :provider_answer_document, Map.merge(answer(reservation), extra))
      )
      |> Repo.update()

    changed(row.organization_id, row.mission_id)
  end

  @doc "Acknowledges an open conflict: it stays listed, sorted last, until resolved."
  @spec acknowledge_conflict(Scope.t(), binary(), binary()) :: {:ok, Row.t()} | {:error, term()}
  def acknowledge_conflict(%Scope{} = scope, mission, id) do
    transition(scope, mission, id, ["open"], fn actor ->
      %{
        conflict_state: "acknowledged",
        conflict_acknowledged_at: DateTime.utc_now(),
        conflict_acknowledged_by: actor
      }
    end)
  end

  @doc "Resolves a conflict by hand (the operator dealt with it); `action` says how."
  @spec resolve_conflict(Scope.t(), binary(), binary(), String.t()) ::
          {:ok, Row.t()} | {:error, term()}
  def resolve_conflict(%Scope{} = scope, mission, id, action)
      when is_binary(action) and action != "" do
    transition(scope, mission, id, @live_conflicts, fn actor ->
      %{
        conflict_state: "resolved",
        conflict_resolved_at: DateTime.utc_now(),
        conflict_resolved_by: actor,
        conflict_resolution_action: String.slice(action, 0, 200)
      }
    end)
  end

  def resolve_conflict(_scope, _mission, _id, _action),
    do: {:error, {:invalid, %{action: "is required"}}}

  defp transition(scope, mission, id, from, attrs) do
    with {:ok, actor} <- conflict_actor(scope, mission),
         %Row{} = row <-
           Repo.get_by(Row,
             organization_id: scope.organization_id,
             mission_id: mission,
             booking_resolution_id: id
           ) || {:error, :attention_item_not_found},
         true <- row.conflict_state in from || {:error, :attention_item_not_open},
         {:ok, row} <- row |> Row.state_changeset(attrs.(actor)) |> Repo.update() do
      changed(row.organization_id, row.mission_id)
      {:ok, row}
    end
  end

  defp conflict_actor(%Scope{user: %{user_id: id, display_name: name}} = scope, mission) do
    with :ok <-
           Policy.authorize(scope, :operate_mission, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }),
         do: {:ok, %{"kind" => "user", "id" => id, "name" => name}}
  end

  defp conflict_actor(_scope, _mission), do: {:error, :forbidden}

  @doc false
  def changed(org, mission) do
    ScopedReadUpdates.publish(:attention_changed, org, mission)
    :ok
  end
end
