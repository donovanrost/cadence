defmodule Cadence.Contacts.AttentionMarkersTest do
  @moduledoc """
  R40 (QA-2212): the settlement, start and release sources read the rows that carry their marker
  (partial indexes) and no longer scan the mission's contacts in Elixir. Each test builds a mission
  holding every state a marker can be in, then compares the source with the reference of the old
  read: all of the mission's rows, filtered in Elixir by the same rule. The same issues must be
  raised, resolved and counted before and after.
  """
  use Cadence.DataCase, async: false

  import Ecto.Query

  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.{ContactSettlementAttention, ContactStartAttention, PassReleaseAttention}
  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Schedule.ContactStore.RealizedContactRow
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.ProviderChangeFixtures

  setup do
    c = ProviderChangeFixtures.setup_contact()
    now = DateTime.utc_now()
    Map.merge(c, %{now: now, since: DateTime.add(now, -60)})
  end

  defp iso(c, seconds), do: c.now |> DateTime.add(seconds) |> DateTime.to_iso8601()

  defp realized!(c, id, scheduled_contact_id, metadata) do
    {:ok, _contact} =
      ContactStore.persist_realized(
        RealizedContact.new(%{
          realized_contact_id: id,
          organization_id: c.organization_id,
          mission_id: c.mission_id,
          scheduled_contact_id: scheduled_contact_id,
          initial_time: c.now,
          realized_at: c.now,
          lifecycle_state: :completed,
          metadata: metadata
        })
      )
  end

  defp settlement(state, extra \\ %{}), do: %{"settlement" => Map.put(extra, "state", state)}

  defp failure(extra),
    do: %{"start_failure" => Map.merge(%{"reason" => "unknown", "first_failed_at" => nil}, extra)}

  defp all_realized(c) do
    from(row in RealizedContactRow,
      where: row.organization_id == ^c.organization_id and row.mission_id == ^c.mission_id
    )
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  defp timestamp(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> at
      _error -> nil
    end
  end

  defp timestamp(_value), do: nil

  defp recent?(at, since), do: at != nil and DateTime.compare(at, since) != :lt

  defp ids(items), do: items |> Enum.map(& &1.id) |> Enum.sort()

  describe "settlement" do
    setup c do
      sid = c.reservation.scheduled_contact_id

      realized!(c, "r-replayed-now", nil, settlement("settled", %{"replayed_at" => iso(c, -10)}))

      realized!(c, "r-replayed-old", nil, settlement("settled", %{"replayed_at" => iso(c, -900)}))

      realized!(c, "r-settled", nil, settlement("settled"))
      realized!(c, "r-open", sid, settlement("unsettled", %{"reason" => "settle_deadline"}))

      realized!(
        c,
        "r-acked-now",
        nil,
        settlement("unsettled", %{
          "acknowledged_at" => iso(c, -5),
          "acknowledged_by" => %{"kind" => "user", "id" => "u-1"}
        })
      )

      realized!(
        c,
        "r-acked-old",
        nil,
        settlement("unsettled", %{"acknowledged_at" => iso(c, -3_600)})
      )

      realized!(c, "r-other", nil, %{})
      :ok
    end

    test "resolved_since is what the old scan of every contact found", c do
      reference =
        for contact <- all_realized(c),
            settlement = contact.metadata["settlement"],
            reduce: [] do
          acc ->
            replayed = timestamp(settlement["replayed_at"])
            acked = timestamp(settlement["acknowledged_at"])

            acc ++
              if(settlement["state"] == "settled" and recent?(replayed, c.since),
                do: [{contact.realized_contact_id, "replayed"}],
                else: []
              ) ++
              if(settlement["state"] == "unsettled" and recent?(acked, c.since),
                do: [{contact.realized_contact_id, "acknowledged"}],
                else: []
              )
        end

      resolved =
        ContactSettlementAttention.resolved_since(c.organization_id, c.mission_id, c.since)

      assert Enum.sort(reference) == [
               {"r-acked-now", "acknowledged"},
               {"r-replayed-now", "replayed"}
             ]

      assert resolved |> Enum.map(&{&1.id, &1.action}) |> Enum.sort() == Enum.sort(reference)

      assert Enum.find(resolved, &(&1.id == "r-replayed-now")).resolved_by == %{
               "kind" => "system"
             }

      assert Enum.find(resolved, &(&1.id == "r-acked-now")).resolved_by ==
               %{"kind" => "user", "id" => "u-1"}
    end

    test "the open items and their count are the unacknowledged unsettled contacts", c do
      assert ContactSettlementAttention.items(c.organization_id, c.mission_id) |> ids() ==
               ["r-open"]

      assert ContactSettlementAttention.counts(c.organization_id, c.mission_id) ==
               %{open: 1, acknowledged: 0}
    end

    test "the keyed read answers the passes asked for and no others", c do
      sid = c.reservation.scheduled_contact_id

      query = %Query{
        scope: nil,
        organization_id: c.organization_id,
        mission_id: c.mission_id,
        now: c.now
      }

      assert [issue] =
               ContactSettlementAttention.pass_issues_for(query, %{
                 reservation_ids: [c.reservation.provider_reservation_id],
                 scheduled_contact_ids: [sid]
               })

      assert issue.pass_refs.reservation_id == c.reservation.provider_reservation_id

      assert ContactSettlementAttention.pass_issues_for(query, %{
               reservation_ids: [],
               scheduled_contact_ids: ["scheduled-of-another-pass"]
             }) == []

      assert ContactSettlementAttention.pass_issues_for(query, %{
               reservation_ids: [],
               scheduled_contact_ids: []
             }) == []

      assert ContactSettlementAttention.items(c.organization_id, c.mission_id, [sid]) |> ids() ==
               ["r-open"]
    end
  end

  describe "start" do
    setup c do
      sid = c.reservation.scheduled_contact_id
      realized!(c, "s-open", sid, failure(%{"first_failed_at" => iso(c, -100)}))
      realized!(c, "s-started", nil, failure(%{"started_at" => iso(c, -5)}))
      realized!(c, "s-started-old", nil, failure(%{"started_at" => iso(c, -900)}))

      realized!(
        c,
        "s-acked",
        nil,
        failure(%{"acknowledged_at" => iso(c, -5), "acknowledged_by" => %{"kind" => "user"}})
      )

      realized!(
        c,
        "s-acked-old",
        nil,
        failure(%{"acknowledged_at" => iso(c, -900), "acknowledged_by" => %{"kind" => "user"}})
      )

      realized!(c, "s-none", nil, %{})
      :ok
    end

    test "the open items and their count are the failures neither started nor acknowledged", c do
      open =
        all_realized(c)
        |> Enum.filter(fn contact ->
          case contact.metadata["start_failure"] do
            %{} = failure ->
              not Map.has_key?(failure, "started_at") and
                not Map.has_key?(failure, "realized_at") and
                not Map.has_key?(failure, "acknowledged_at")

            _none ->
              false
          end
        end)
        |> Enum.map(& &1.realized_contact_id)

      assert open == ["s-open"]

      assert ContactStartAttention.items(c.organization_id, c.mission_id) |> ids() == open

      assert ContactStartAttention.counts(c.organization_id, c.mission_id) == %{
               open: 1,
               acknowledged: 0
             }
    end

    test "resolved_since is the started and acknowledged failures of the last minute", c do
      resolved = ContactStartAttention.resolved_since(c.organization_id, c.mission_id, c.since)

      assert resolved |> Enum.map(&{&1.id, &1.action}) |> Enum.sort() ==
               [{"s-acked", "acknowledged"}, {"s-started", "started"}]
    end

    test "the keyed read answers the passes asked for and no others", c do
      sid = c.reservation.scheduled_contact_id

      query = %Query{
        scope: nil,
        organization_id: c.organization_id,
        mission_id: c.mission_id,
        now: c.now
      }

      assert [issue] =
               ContactStartAttention.pass_issues_for(query, %{
                 reservation_ids: [],
                 scheduled_contact_ids: [sid]
               })

      assert issue.id == "attention:contact_start:s-open"

      assert ContactStartAttention.pass_issues_for(query, %{
               reservation_ids: [],
               scheduled_contact_ids: ["another"]
             }) == []
    end
  end

  describe "release" do
    defp cancel_failure!(c, changes) do
      id = c.reservation.provider_reservation_id

      metadata =
        JsonDocument.wrap_value(%{
          "cancel_failure" => %{"outcome" => "refused", "recorded_at" => iso(c, -30)}
        })

      Repo.update_all(
        from(row in ProviderReservationRow, where: row.provider_reservation_id == ^id),
        set: [metadata: metadata] ++ changes
      )
    end

    test "a failed cancel on a live booking is open until the pass ends", c do
      cancel_failure!(c, ends_at: DateTime.add(c.now, 600), lifecycle_state: "confirmed")

      assert PassReleaseAttention.items(c.organization_id, c.mission_id) |> ids() ==
               [c.reservation.provider_reservation_id]

      assert PassReleaseAttention.counts(c.organization_id, c.mission_id) ==
               %{open: 1, acknowledged: 0}

      assert PassReleaseAttention.resolved_since(c.organization_id, c.mission_id, c.since) == []

      query = %Query{
        scope: nil,
        organization_id: c.organization_id,
        mission_id: c.mission_id,
        now: c.now
      }

      assert [_issue] =
               PassReleaseAttention.pass_issues_for(query, %{
                 reservation_ids: [c.reservation.provider_reservation_id],
                 scheduled_contact_ids: []
               })

      assert PassReleaseAttention.pass_issues_for(query, %{
               reservation_ids: ["another"],
               scheduled_contact_ids: []
             }) == []
    end

    test "a canceled booking resolves at its update time, an ended pass at its end", c do
      cancel_failure!(c,
        ends_at: DateTime.add(c.now, 600),
        lifecycle_state: "canceled",
        updated_at: DateTime.add(c.now, -10)
      )

      assert PassReleaseAttention.items(c.organization_id, c.mission_id) == []
      assert PassReleaseAttention.counts(c.organization_id, c.mission_id).open == 0

      assert [%{action: "canceled"}] =
               PassReleaseAttention.resolved_since(c.organization_id, c.mission_id, c.since)

      cancel_failure!(c,
        ends_at: DateTime.add(c.now, -20),
        lifecycle_state: "confirmed",
        updated_at: DateTime.add(c.now, -3_000)
      )

      assert [%{action: "pass ended"}] =
               PassReleaseAttention.resolved_since(c.organization_id, c.mission_id, c.since)

      assert PassReleaseAttention.resolved_since(
               c.organization_id,
               c.mission_id,
               DateTime.add(c.now, -5)
             ) == []
    end
  end
end
