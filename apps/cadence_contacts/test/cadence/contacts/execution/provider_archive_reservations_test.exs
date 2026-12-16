defmodule Cadence.Contacts.Execution.ProviderArchiveReservationsTest do
  use Cadence.DataCase, async: false

  alias Cadence.Boundary.Ids
  alias Cadence.ContactScheduleFixtures

  alias Cadence.Contacts.Bookings.{
    ProviderBooking,
    ProviderReservationReconciler,
    ProviderReservations
  }

  alias Cadence.Contacts.Execution
  alias Cadence.Contacts.Schedule

  alias Cadence.Attention.Issues
  alias Cadence.Contacts.ProviderArchiveAttention
  alias Cadence.GroundNetwork.MissionProviders
  alias Cadence.GroundNetwork.{ProviderAudit, ProviderSetup}
  alias Cadence.GroundNetwork.ProviderScheduling
  alias Cadence.TestSupport.FakeProviderClient
  alias Ecto.Adapters.SQL.Sandbox

  setup do
    ContactScheduleFixtures.setup_schedule()
  end

  test "default archive identifies both upcoming and running bookings on older provider versions",
       c do
    {:ok, future} = book(c, 600)
    {:ok, running} = book(c, -60)
    assert {:ok, _} = status(c, running, "active")
    provider_id = c.provider.provider_id

    assert {:ok, newer} =
             ProviderSetup.version_provider(c.organization_id, c.mission_id, provider_id, %{
               display_name: "Current provider"
             })

    assert {:error,
            {:provider_has_live_reservations,
             %{
               entity: %{kind: "provider", id: ^provider_id, name: "Current provider"},
               uses: %{booked_passes: %{count: 2, items: [first, second]}}
             }}} = archive(c)

    assert first.id == running.provider_reservation.provider_reservation_id
    assert first.state == "active"

    assert first.spacecraft == %{
             id: c.spacecraft.spacecraft_id,
             name: c.spacecraft.display_name,
             scid: c.spacecraft.scid
           }

    assert second.id == future.provider_reservation.provider_reservation_id
    assert second.state == "confirmed"
    assert second.starts_at == future.provider_reservation.starts_at
    assert second.ends_at == future.provider_reservation.ends_at

    assert {:ok, ^newer} =
             ProviderSetup.fetch_provider(c.organization_id, c.mission_id, provider_id)
  end

  test "terminal bookings stay readable after a normal archive", c do
    {:ok, booked} = book(c, 900)
    assert {:ok, %{} = canceled} = status(c, booked, "canceled")
    assert {:ok, %{lifecycle_state: :archived}} = archive(c)
    assert {:ok, ^canceled} = fetch(c, booked)
  end

  test "refusal counts all bookings and returns at most ten in time order", c do
    for seconds <- 12..1//-1 do
      assert {:ok, _booking} = book(c, seconds * 600)
    end

    assert {:error,
            {:provider_has_live_reservations,
             %{uses: %{booked_passes: %{count: 12, next_at: next_at, items: sample}}}}} =
             archive(c)

    assert length(sample) == 10
    assert hd(sample).starts_at == next_at
    assert Enum.sort_by(sample, & &1.starts_at, DateTime) == sample
  end

  test "an admitted booking blocks archive before the provider answers", c do
    assert {:ok, _} =
             book(c, 600,
               on_reserve: fn _attrs ->
                 assert {:error,
                         {:provider_has_live_reservations,
                          %{uses: %{booked_passes: %{count: 1, items: [%{state: "requesting"}]}}}}} =
                          archive(c)
               end
             )
  end

  test "archive holds the same lock booking admission uses, and a later booking is refused", c do
    org = c.organization_id
    mission = c.mission_id
    provider_id = c.provider.provider_id

    Repo.transaction(fn ->
      assert {:ok, %{lifecycle_state: :archived}} = archive(c)

      probe =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            Repo.query!("SELECT pg_try_advisory_xact_lock_shared(hashtextextended($1, 0))", [
              "mission_provider_archive:#{org}:#{mission}:#{provider_id}"
            ]).rows
          end)
        end)

      assert [[false]] = Task.await(probe)
    end)

    assert {:error, :mission_provider_archived} =
             book(c, 600, on_reserve: fn _attrs -> flunk("sent a booking after archive") end)
  end

  test "a provider answer in flight cannot reopen a booking abandoned by archive", c do
    assert {:error, :mission_provider_archived} =
             book(c, 600,
               on_reserve: fn _attrs ->
                 assert {:ok, _} = archive(c, %{"leave_live_reservations" => true})
               end
             )

    assert [%{lifecycle_state: :abandoned_by_archive, response_document: %{}}] =
             ProviderReservations.list_for_mission(c.organization_id, c.mission_id)

    assert Schedule.list_scheduled_contacts(c.organization_id, c.mission_id) == []
  end

  test "archive anyway audits the bookings, cancels local schedules, and groups attention", c do
    {:ok, first} = book(c, 600)
    {:ok, second} = book(c, 1_800)
    ids = Enum.map([first, second], & &1.provider_reservation.provider_reservation_id)

    assert {:ok, %{lifecycle_state: :archived}} =
             archive(c, %{"leave_live_reservations" => true})

    for booking <- [first, second] do
      assert {:ok, abandoned} = fetch(c, booking)
      assert abandoned.lifecycle_state == :abandoned_by_archive
      assert abandoned.provider_status == booking.provider_reservation.provider_status
      assert abandoned.response_document == booking.provider_reservation.response_document
      assert abandoned.metadata["archive_abandonment"]["reason"] == "Provider stopped answering"
      assert abandoned.metadata["archive_abandonment"]["actor"]["id"] == c.scope.user.user_id

      scheduled_id = booking.scheduled_contact.scheduled_contact_id

      assert {:ok, %{lifecycle_state: :canceled}} =
               Schedule.fetch_scheduled_contact(c.organization_id, c.mission_id, scheduled_id)

      assert {:error, :scheduled_contact_canceled} =
               Execution.realize_scheduled_contact(
                 c.organization_id,
                 c.mission_id,
                 scheduled_id,
                 []
               )
    end

    assert [audit] =
             ProviderAudit.list_entries(c.organization_id, actions: ["mission_provider.archive"])

    assert audit.actor_document["id"] == c.scope.user.user_id
    assert Enum.sort(audit.decision_document["reservation_ids"]) == Enum.sort(ids)

    assert {:ok, %{issues: issues}} = Issues.load(c.scope, c.mission_id)
    assert [finding] = for(%{source: "provider_archive"} = issue <- issues, do: issue.fields.item)
    assert finding.title == "Bookings left with archived provider #{c.provider.display_name}"
    assert finding.reservation_count == 2
    assert Enum.map(finding.passes, & &1.id) == ids
  end

  test "archive attention counts all open windows and names the earliest ten", c do
    bookings =
      for seconds <- 12..1//-1 do
        {:ok, booking} = book(c, seconds * 600)
        booking.provider_reservation
      end

    assert {:ok, _archived} = archive(c, %{"leave_live_reservations" => true})
    assert {[finding], []} = archive_attention(c, DateTime.utc_now())
    assert finding.reservation_count == 12

    earliest_ids =
      bookings
      |> Enum.sort_by(& &1.starts_at, DateTime)
      |> Enum.take(10)
      |> Enum.map(& &1.provider_reservation_id)

    assert Enum.map(finding.passes, & &1.id) == earliest_ids
  end

  test "archive attention expires at the last window end and fades out after 60 seconds", c do
    {:ok, first} = book(c, 600)
    {:ok, last} = book(c, 1_800)
    assert {:ok, _archived} = archive(c, %{"leave_live_reservations" => true})

    earlier_end = first.provider_reservation.ends_at
    last_end = last.provider_reservation.ends_at
    last_id = last.provider_reservation.provider_reservation_id
    provider_id = c.provider.provider_id
    just_before_end = DateTime.add(last_end, -1, :second)

    assert {[%{reservation_count: 1, passes: [%{id: ^last_id}]}], []} =
             archive_attention(c, earlier_end)

    assert {[%{reservation_count: 1}], []} = archive_attention(c, just_before_end)

    assert %{open: 1} =
             ProviderArchiveAttention.counts(c.organization_id, c.mission_id, just_before_end)

    assert {[], [%{key: ^provider_id, action: "expired", resolved_at: ^last_end}]} =
             archive_attention(c, last_end)

    assert %{open: 0} = ProviderArchiveAttention.counts(c.organization_id, c.mission_id, last_end)
    assert {[], []} = archive_attention(c, DateTime.add(last_end, 61, :second))
  end

  test "abandoning a running booking after its window ends creates no expiry", c do
    {:ok, running} = book(c, -610)
    assert {:ok, _active} = status(c, running, "active")
    assert {:ok, _archived} = archive(c, %{"leave_live_reservations" => true})
    assert {[], []} = archive_attention(c, DateTime.utc_now())
  end

  test "cancel, status refresh and due polling refuse an archived provider", c do
    {:ok, booked} = book(c, -1_800)
    assert {:ok, %{lifecycle_state: :archived}} = archive(c)
    reservation = booked.provider_reservation

    opts = [
      client: FakeProviderClient,
      on_cancel: fn _ref -> flunk("sent a cancellation after archive") end,
      on_describe: fn _ref -> flunk("refreshed an archived provider") end
    ]

    assert {:error, :mission_provider_archived} =
             ProviderBooking.cancel(
               c.organization_id,
               c.mission_id,
               reservation.provider_reservation_id,
               opts
             )

    assert {:error, :mission_provider_archived} =
             ProviderReservationReconciler.reconcile_reservation(reservation, opts)

    assert {:ok, %{processed: 0}} =
             ProviderReservationReconciler.reconcile_due(c.organization_id, opts)

    assert {:ok, ^reservation} = fetch(c, booked)
  end

  defp archive(c, opts \\ %{}) do
    MissionProviders.archive(
      c.scope,
      c.mission_id,
      c.provider.provider_id,
      Map.put(opts, "reason", "Provider stopped answering")
    )
  end

  defp archive_attention(c, now) do
    {:ok, %{issues: issues, resolved: resolved}} =
      Issues.load(c.scope, c.mission_id, now: now)

    from_archive? = &(&1.source == "provider_archive")
    items = for issue <- issues, from_archive?.(issue), do: issue.fields.item
    {items, Enum.filter(resolved, from_archive?)}
  end

  defp book(c, seconds, opts \\ []) do
    route = c.route
    id = Ids.new("opportunity")
    starts_at = DateTime.utc_now() |> DateTime.add(seconds) |> DateTime.truncate(:second)
    ends_at = DateTime.add(starts_at, 600)

    attrs =
      Map.merge(ProviderScheduling.route_evidence(route), %{
        "opportunity_ref" => id,
        "cadence_spacecraft_id" => route.spacecraft_id,
        "ground_station_ref" => "station-alpha",
        "starts_at" => DateTime.to_iso8601(starts_at),
        "ends_at" => DateTime.to_iso8601(ends_at),
        "source_endpoint_refs" => [route.source_endpoint_id],
        "path_template_ids" => [route.path_template_id],
        "path_template_refs" => [
          %{
            "path_template_id" => route.path_template_id,
            "version" => route.path_template_version
          }
        ]
      })

    ProviderBooking.reserve(
      c.organization_id,
      c.mission_id,
      route.provider_id,
      attrs,
      [client: FakeProviderClient, provider_contact_id: id] ++ opts
    )
  end

  defp status(c, booking, state) do
    reservation = booking.provider_reservation

    ProviderReservations.apply_provider_status(
      c.organization_id,
      c.mission_id,
      reservation.provider_reservation_id,
      Map.put(reservation.response_document, "status", state)
    )
  end

  defp fetch(c, booking),
    do:
      ProviderReservations.fetch(
        c.organization_id,
        c.mission_id,
        booking.provider_reservation.provider_reservation_id
      )
end
