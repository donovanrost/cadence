defmodule Cadence.Contacts.Bookings.BookingOutcomesTest do
  @moduledoc """
  A provider's answer reaches the plan through the registered listeners (ADR-026 decision 4):
  synchronously in the caller's process, joining the caller's transaction, with errors returned.
  """
  use Cadence.DataCase, async: false

  alias Cadence.ContactPlanExecutionFixtures, as: Plan
  alias Cadence.Contacts.Bookings.BookingOutcomes
  alias Cadence.Contacts.Bookings.ProviderReservations
  alias Cadence.Control.ContactPlanning.BookingOutcomeListener
  alias Cadence.Control.ContactPlanning.ContactPlanExecutions
  alias Cadence.Platform.Repo

  defmodule Probe do
    @moduledoc false
    @behaviour Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener

    alias Cadence.Platform.Repo

    def booking_settled(_reservation) do
      send(self(), {:settled, self(), Repo.in_transaction?()})
      Application.get_env(:cadence_contacts, :booking_outcome_probe_result, :ok)
    end

    def booking_lost(_reservation), do: :ok
  end

  setup do
    c = Plan.setup_plan()

    assert {:ok, %{items: [first, _second]}} =
             ContactPlanExecutions.execute(
               c.member_scope,
               c.mission_id,
               c.plan.contact_plan_id,
               now: DateTime.add(Plan.now(), 2, :second),
               resolve_route: c.resolve_route,
               reserve: Plan.reserver("pending")
             )

    assert first.lifecycle_state == :uncertain

    registered = Application.fetch_env!(:cadence_contacts, :booking_outcome_listeners)
    Application.put_env(:cadence_contacts, :booking_outcome_listeners, [Probe | registered])

    on_exit(fn ->
      Application.put_env(:cadence_contacts, :booking_outcome_listeners, registered)
      Application.delete_env(:cadence_contacts, :booking_outcome_probe_result)
    end)

    Map.put(c, :first, first)
  end

  defp confirm(c, item) do
    {:ok, reservation} =
      ProviderReservations.fetch(c.organization_id, c.mission_id, item.provider_reservation_id)

    response =
      Map.merge(reservation.provider_confirmed_snapshot_document, %{
        "id" => reservation.provider_contact_ref,
        "provider_revision" => reservation.provider_revision + 1,
        "status" => "confirmed",
        "provider_status" => "confirmed"
      })

    ProviderReservations.apply_provider_status(
      c.organization_id,
      c.mission_id,
      reservation.provider_reservation_id,
      response
    )
  end

  defp state(c, item) do
    {:ok, current} =
      ContactPlanExecutions.fetch_item(
        c.organization_id,
        c.mission_id,
        item.contact_plan_execution_item_id
      )

    current.lifecycle_state
  end

  test "the planning listener is the one the composition registers" do
    assert BookingOutcomeListener in Application.fetch_env!(
             :cadence_contacts,
             :booking_outcome_listeners
           )
  end

  test "listeners run synchronously in the caller's process, before the answer returns", c do
    assert {:ok, %{lifecycle_state: :confirmed}} = confirm(c, c.first)

    me = self()
    assert_received {:settled, ^me, false}
    assert state(c, c.first) == :reserved
  end

  test "the plan follows the answer inside a caller's transaction, and rolls back with it", c do
    assert {:error, :undo} =
             Repo.transaction(fn ->
               assert {:ok, %{lifecycle_state: :confirmed}} = confirm(c, c.first)
               assert state(c, c.first) == :reserved
               Repo.rollback(:undo)
             end)

    me = self()
    assert_received {:settled, ^me, true}
    assert state(c, c.first) == :uncertain
  end

  test "a listener's error is the answer's error, and later listeners do not run", c do
    Application.put_env(:cadence_contacts, :booking_outcome_probe_result, {:error, :boom})

    assert {:error, :boom} = confirm(c, c.first)
    assert state(c, c.first) == :uncertain
  end

  test "the composition registers the contact cancel ahead of the plan listener" do
    assert [
             Cadence.Contacts.Execution.LostBookingContacts,
             BookingOutcomeListener
           ] ==
             Enum.filter(
               Application.fetch_env!(:cadence_contacts, :booking_outcome_listeners),
               &(&1 != Probe)
             )
  end

  defmodule Recorder do
    @moduledoc false
    @behaviour Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener

    def booking_settled(_reservation), do: :ok

    def booking_lost(_reservation) do
      send(self(), {:lost, :recorder})
      Application.get_env(:cadence_contacts, :recorder_lost_result, :ok)
    end
  end

  defmodule Second do
    @moduledoc false
    @behaviour Cadence.Contacts.Bookings.Contracts.BookingOutcomeListener

    def booking_settled(_reservation), do: :ok

    def booking_lost(_reservation) do
      send(self(), {:lost, :second})
      :ok
    end
  end

  test "lost reaches the listeners in registration order and an error stops the rest", c do
    {:ok, reservation} =
      ProviderReservations.fetch(c.organization_id, c.mission_id, c.first.provider_reservation_id)

    registered = Application.fetch_env!(:cadence_contacts, :booking_outcome_listeners)
    Application.put_env(:cadence_contacts, :booking_outcome_listeners, [Recorder, Second])
    on_exit(fn -> Application.delete_env(:cadence_contacts, :recorder_lost_result) end)

    assert :ok = BookingOutcomes.lost(reservation)
    assert_received {:lost, :recorder}
    assert_received {:lost, :second}

    Application.put_env(:cadence_contacts, :recorder_lost_result, {:error, :cancel_failed})
    assert {:error, :cancel_failed} = BookingOutcomes.lost(reservation)
    assert_received {:lost, :recorder}
    refute_received {:lost, :second}

    Application.put_env(:cadence_contacts, :booking_outcome_listeners, registered)
  end
end
