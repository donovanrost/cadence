defmodule Cadence.Control.ContactPlanning.UnconfirmedBookings do
  @moduledoc """
  Operator resolution of unconfirmed bookings (DECISIONS #53).

  `resolve/6` takes a booking whose provider hasn't answered past the confirmation window
  (#52). It always re-reads the provider first; a decisive answer settles the item and no
  operator claim is recorded beyond the audit row. Otherwise:

  - **Mark booked** (provider reference + note): the reservation stays at the provider's state
    but carries the operator's attestation, so its scheduled contact materializes with evidence
    `operator_attested`, and no `:command_window` until the provider itself confirms uplink.
    The item becomes `reserved`.
  - **Mark not booked** (note): Cadence sends the provider cancel first, then fails the item
    with `operator_not_booked`, which feeds repair like `booking_lost`.

  The resolution is recorded in Contacts' ledger (`Bookings.record_booking_resolution/3`), which
  also checks later provider answers against it and keeps the conflicts they can raise (#54).
  """

  alias Cadence.Contacts.Bookings
  alias Cadence.Contacts.Bookings.Contracts.{BookingResolution, ProviderReservation}
  alias Cadence.Control.ContactPlanning.ContactPlanExecutions
  alias Cadence.Management.ContactPlanning, as: ManagementPlanning
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates

  @decisive ~w(confirmed active completed rejected failed canceled)a

  @doc """
  Resolves one unconfirmed booking. `attrs`: `"note"` (required) and, for `:booked`,
  `"provider_reference"`. Options: `:now`, `:confirmation_window_ms`, `:reconcile` (fresh
  provider read), `:cancel` (provider cancel).
  """
  @spec resolve(Scope.t(), binary(), binary(), :booked | :not_booked, map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def resolve(%Scope{} = scope, mission_id, item_id, action, attrs, opts \\ [])
      when action in [:booked, :not_booked] do
    org = scope.organization_id

    with {:ok, actor} <- authorize(scope),
         {:ok, input} <- input(action, attrs),
         {:ok, item} <- ContactPlanExecutions.fetch_item(org, mission_id, item_id),
         :ok <- unconfirmed(item, opts),
         {:ok, reservation} <-
           Bookings.fetch_provider_reservation(org, mission_id, item.provider_reservation_id) do
      {answer, reservation} = fresh_read(reservation, opts)
      row = resolution_attrs(action, input, actor, answer)

      result =
        if reservation.lifecycle_state in @decisive,
          do: settle_from_provider(item, reservation, row, opts),
          else: apply_action(action, item, reservation, row, opts)

      if match?({:ok, _}, result),
        do: ScopedReadUpdates.publish(:attention_changed, org, mission_id)

      result
    end
  end

  ## Resolve steps

  defp authorize(%Scope{user: %{user_id: id, display_name: name}} = scope) do
    with :ok <-
           Policy.authorize(scope, :approve_contact_plans, %{
             organization_id: scope.organization_id
           }) do
      {:ok, %{"kind" => "user", "id" => id, "name" => name}}
    end
  end

  defp authorize(_scope), do: {:error, :forbidden}

  defp input(action, attrs) when is_map(attrs) do
    note = text(attrs["note"])
    reference = text(attrs["provider_reference"])

    cond do
      is_nil(note) ->
        {:error, {:invalid, %{note: "is required"}}}

      action == :booked and is_nil(reference) ->
        {:error, {:invalid, %{provider_reference: "is required"}}}

      true ->
        {:ok, %{note: note, provider_reference: if(action == :booked, do: reference)}}
    end
  end

  defp input(_action, _attrs), do: {:error, {:invalid, %{note: "is required"}}}

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> String.slice(trimmed, 0, 2_000)
    end
  end

  defp text(_value), do: nil

  defp unconfirmed(item, opts) do
    cond do
      ManagementPlanning.confirmation_overdue?(item, opts) ->
        :ok

      resolved = Bookings.booking_resolution_for_item(item.contact_plan_execution_item_id) ->
        {:error, {:booking_already_resolved, resolved.actor_document}}

      true ->
        {:error, :booking_not_unconfirmed}
    end
  end

  defp fresh_read(reservation, opts) do
    reconcile =
      Keyword.get(opts, :reconcile, &Bookings.reconcile_provider_reservation/1)

    read_at = DateTime.to_iso8601(DateTime.utc_now())

    case reconcile.(reservation) do
      {:ok, %ProviderReservation{} = updated} ->
        {%{"status" => Atom.to_string(updated.lifecycle_state), "read_at" => read_at}, updated}

      error ->
        {%{"error" => inspect(error_reason(error)), "read_at" => read_at}, refetch(reservation)}
    end
  end

  defp error_reason({:error, _reservation, reason}), do: reason
  defp error_reason({:error, reason}), do: reason
  defp error_reason(other), do: other

  defp refetch(reservation) do
    case Bookings.fetch_provider_reservation(
           reservation.organization_id,
           reservation.mission_id,
           reservation.provider_reservation_id
         ) do
      {:ok, current} -> current
      _missing -> reservation
    end
  end

  # The provider answered on the re-read: settle the item from that answer, record the audit
  # row, and claim nothing.
  defp settle_from_provider(item, reservation, row, opts) do
    Repo.transaction(fn ->
      {:ok, current} =
        ContactPlanExecutions.fetch_item(
          item.organization_id,
          item.mission_id,
          item.contact_plan_execution_item_id
        )

      with {:ok, settled} <- settle_item(current, reservation, opts),
           {:ok, _plan, _items} <- project(settled, opts),
           {:ok, inserted} <-
             Bookings.record_booking_resolution(
               item,
               reservation,
               Map.put(row, :outcome, "provider_answered")
             ) do
        %{outcome: :provider_answered, item: settled, resolution: inserted}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp settle_item(
         %{lifecycle_state: :uncertain} = item,
         %{lifecycle_state: :canceled} = r,
         opts
       ),
       do:
         ContactPlanExecutions.finish_item(
           item,
           :failed,
           r.provider_reservation_id,
           %{"code" => "provider_canceled"},
           opts
         )

  defp settle_item(%{lifecycle_state: :uncertain} = item, reservation, opts),
    do: ContactPlanExecutions.finish_with_reservation(item, reservation, opts)

  defp settle_item(item, _reservation, _opts), do: {:ok, item}

  defp apply_action(:booked, item, reservation, row, opts) do
    Repo.transaction(fn ->
      with {:ok, inserted} <-
             Bookings.record_booking_resolution(
               item,
               reservation,
               Map.put(row, :outcome, "attested")
             ),
           {:ok, _} <- Bookings.attest_provider_booking(reservation, marker_document(inserted)),
           {:ok, reserved} <-
             ContactPlanExecutions.finish_item(
               item,
               :reserved,
               reservation.provider_reservation_id,
               %{
                 "evidence" => "operator_attested",
                 "resolution_id" => inserted.booking_resolution_id,
                 "resolved_by" => Map.take(inserted.actor_document || %{}, ["kind", "id"]),
                 "resolved_at" => DateTime.to_iso8601(inserted.inserted_at)
               },
               opts
             ),
           {:ok, _plan, _items} <- project(reserved, opts) do
        %{outcome: :attested, item: reserved, resolution: inserted}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp apply_action(:not_booked, item, reservation, row, opts) do
    with {:ok, inserted} <- Repo.transaction(fn -> record_not_booked(item, reservation, row) end) do
      cancel = Keyword.get(opts, :cancel, &Bookings.cancel_provider_booking/3)

      canceled =
        cancel.(item.organization_id, item.mission_id, reservation.provider_reservation_id)

      finish_not_booked(item, inserted, canceled, opts)
    end
  end

  # The decision and the reservation marker are written before the provider cancel, so a
  # confirmation that races it is already caught as a conflict.
  defp record_not_booked(item, reservation, row) do
    with {:ok, inserted} <-
           Bookings.record_booking_resolution(
             item,
             reservation,
             Map.put(row, :outcome, "not_booked")
           ),
         {:ok, _} <-
           Bookings.put_operator_resolution(reservation, marker_document(inserted)) do
      inserted
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp finish_not_booked(item, inserted, canceled, opts) do
    error = %{
      "code" => "operator_not_booked",
      "resolution_id" => inserted.booking_resolution_id,
      # ux U29 "by <name> at <time>".
      "resolved_by" => Map.take(inserted.actor_document || %{}, ["kind", "id"]),
      "resolved_at" => DateTime.to_iso8601(inserted.inserted_at)
    }

    Repo.transaction(fn ->
      with {:ok, current} <-
             ContactPlanExecutions.fetch_item(
               item.organization_id,
               item.mission_id,
               item.contact_plan_execution_item_id
             ),
           {:ok, failed} <-
             ContactPlanExecutions.finish_item(
               current,
               :failed,
               item.provider_reservation_id,
               error,
               opts
             ),
           {:ok, _plan, _items} <- project(failed, opts) do
        row = Bookings.record_booking_cancel_result(inserted.booking_resolution_id, canceled)
        %{outcome: :not_booked, item: failed, resolution: row}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp project(item, opts),
    do:
      ContactPlanExecutions.project_plan(
        item.organization_id,
        item.mission_id,
        item.contact_plan_id,
        item.contact_plan_version,
        opts
      )

  defp marker_document(%BookingResolution{} = row) do
    %{
      "resolution_id" => row.booking_resolution_id,
      "action" => row.action,
      "provider_reference" => row.provider_reference,
      "actor" => row.actor_document,
      "at" => DateTime.to_iso8601(row.inserted_at)
    }
  end

  defp resolution_attrs(action, input, actor, answer) do
    %{
      action: action,
      provider_reference: input.provider_reference,
      note: input.note,
      actor: actor,
      provider_answer: answer
    }
  end
end
