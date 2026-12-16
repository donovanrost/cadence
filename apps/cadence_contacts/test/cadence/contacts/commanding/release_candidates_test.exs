defmodule Cadence.Contacts.Execution.ReleaseCandidatesTest do
  @moduledoc """
  `Execution.release_candidates/3` answers what asking `Execution.command_window/4` about every
  booked, releasable contact answers, from a fixed number of reads however many contacts there are.
  """
  use Cadence.DataCase, async: false

  import Ecto.Query

  alias Cadence.Contacts.Bookings.ProviderChangeApprovals
  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.Execution
  alias Cadence.Contacts.ProviderChangeAttention
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.ProviderChangeFixtures

  setup do
    c = ProviderChangeFixtures.setup_contact()
    Map.put(c, :at, DateTime.add(c.reservation.starts_at, 10))
  end

  defp realized(c, suffix, overrides) do
    reservation = c.reservation

    attrs =
      Map.merge(
        %{
          realized_contact_id: "#{reservation.scheduled_contact_id}_#{suffix}",
          organization_id: c.organization_id,
          mission_id: c.mission_id,
          scheduled_contact_id: reservation.scheduled_contact_id,
          source_endpoint_refs: reservation.source_endpoint_refs,
          paths: [],
          metadata: %{"provider_reservation_id" => reservation.provider_reservation_id}
        },
        overrides
      )

    {:ok, contact} =
      Schedule.persist_realized_contact(c.organization_id, RealizedContact.new(attrs))

    contact
  end

  # The rule the batch replaces, asked of every contact one by one.
  defp one_by_one(c, at) do
    c.organization_id
    |> Schedule.list_realized_contacts(c.mission_id)
    |> Enum.filter(fn contact ->
      contact.scheduled_contact_id != nil and contact.lifecycle_state in [:defined, :active] and
        Execution.command_window(c.organization_id, c.mission_id, contact, at) == :ok
    end)
    |> Enum.map(& &1.realized_contact_id)
    |> Enum.sort()
  end

  defp batch(c, at) do
    c.organization_id
    |> Execution.release_candidates(c.mission_id, at)
    |> Enum.map(& &1.realized_contact_id)
    |> Enum.sort()
  end

  defp mixed(c) do
    open = realized(c, "open", %{})
    realized(c, "hand", %{scheduled_contact_id: nil, metadata: %{}})
    realized(c, "unknown_booking", %{scheduled_contact_id: "scheduled-gone", metadata: %{}})
    realized(c, "no_reservation", %{metadata: %{"provider_reservation_id" => "reservation-gone"}})
    realized(c, "ended", %{lifecycle_state: :completed})
    open
  end

  test "the same contacts as asking about each one, before, inside and after the pass", c do
    open = mixed(c)
    %{starts_at: starts_at, ends_at: ends_at} = c.reservation

    for at <- [DateTime.add(starts_at, -1), starts_at, c.at, DateTime.add(ends_at, -1), ends_at] do
      assert batch(c, at) == one_by_one(c, at)
    end

    assert open.realized_contact_id in batch(c, c.at)
    assert batch(c, ends_at) == one_by_one(c, ends_at)
    refute Enum.any?(batch(c, c.at), &String.ends_with?(&1, "_hand"))
  end

  test "the by-id path agrees with the batch and keeps its error shapes", c do
    open = mixed(c)
    %{starts_at: starts_at, ends_at: ends_at} = c.reservation
    org = c.organization_id
    mission = c.mission_id

    assert {:ok, %RealizedContact{}} =
             Execution.fetch_releasable_contact(org, mission, open.realized_contact_id, c.at)

    assert {:error, {:realized_contact_not_releasable, ended_id, :completed}} =
             Execution.fetch_releasable_contact(
               org,
               mission,
               "#{c.reservation.scheduled_contact_id}_ended",
               c.at
             )

    assert ended_id == "#{c.reservation.scheduled_contact_id}_ended"

    assert {:error, {:command_window_closed, _id, :outside_pass}} =
             Execution.fetch_releasable_contact(
               org,
               mission,
               open.realized_contact_id,
               DateTime.add(ends_at, 1)
             )

    assert {:error, _not_found} = Execution.fetch_releasable_contact(org, mission, "nope", c.at)

    for at <- [DateTime.add(starts_at, -1), c.at, ends_at] do
      by_id =
        for id <- batch(c, at) ++ ["#{c.reservation.scheduled_contact_id}_ended"],
            match?({:ok, _}, Execution.fetch_releasable_contact(org, mission, id, at)),
            do: id

      assert Enum.sort(by_id) == batch(c, at)
    end
  end

  test "a dropped uplink leg closes the window for the batch as it does for one contact", c do
    open = mixed(c)
    assert open.realized_contact_id in batch(c, c.at)

    request_uplink!(c)

    assert {:ok, _} =
             ProviderChangeFixtures.advance(c, 2, %{"uplink" => %{"status" => "included"}})

    assert batch(c, c.at) == one_by_one(c, c.at)

    assert {:ok, _} =
             ProviderChangeFixtures.advance(c, 3, %{
               "uplink" => %{"status" => "rejected", "status_reason" => "antenna lost"}
             })

    accept_pending!(c)
    dropped = batch(c, c.at)
    assert dropped == one_by_one(c, c.at)
    refute Enum.any?(dropped, &String.ends_with?(&1, "_open"))
    assert batch(c, c.at) == one_by_one(c, c.at)
  end

  test "the number of reads does not grow with the number of contacts", c do
    realized(c, "first", %{})

    few =
      count_queries(fn -> Execution.release_candidates(c.organization_id, c.mission_id, c.at) end)

    for n <- 1..8, do: realized(c, "more_#{n}", %{})

    many =
      count_queries(fn -> Execution.release_candidates(c.organization_id, c.mission_id, c.at) end)

    assert many == few
    assert many <= 3
    assert length(batch(c, c.at)) == 9
  end

  defp request_uplink!(c) do
    id = c.reservation.provider_reservation_id

    row =
      Repo.one!(from(row in ProviderReservationRow, where: row.provider_reservation_id == ^id))

    request =
      row.request_document
      |> JsonDocument.unwrap_value()
      |> Map.put("uplink", %{"routing_rule_id" => "route-uplink"})

    row
    |> Ecto.Changeset.change(request_document: JsonDocument.wrap_value(request))
    |> Repo.update!()
  end

  defp accept_pending!(c) do
    for item <- ProviderChangeAttention.items(c.organization_id, c.mission_id) do
      %{proposal_hash: hash} = item.provider_change

      {:ok, _approved} =
        ProviderChangeApprovals.approve(c.admin_scope, item.id, hash, "Accept the change")
    end

    :ok
  end

  defp count_queries(fun) do
    parent = self()
    ref = make_ref()
    handler = fn _event, _measurements, _metadata, _config -> send(parent, {ref, :query}) end
    id = inspect(ref)
    :telemetry.attach(id, [:cadence, :repo, :query], handler, nil)

    try do
      fun.()
    after
      :telemetry.detach(id)
    end

    drain(ref, 0)
  end

  defp drain(ref, n) do
    receive do
      {^ref, :query} -> drain(ref, n + 1)
    after
      0 -> n
    end
  end
end
