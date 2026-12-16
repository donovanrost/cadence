defmodule Cadence.Contacts.ProviderChangeAttentionTest do
  @moduledoc "§11 L14: provider changes waiting for a decision, as attention items."
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.Bookings.ProviderChangeApprovals
  alias Cadence.Contacts.Bookings.{ProviderReservationChanges, ProviderReservationReconciler}
  alias Cadence.Contacts.ProviderChangeAttention

  alias Cadence.Attention.Issues
  alias Cadence.GroundNetwork.ProviderAudit
  alias Cadence.ProviderChangeFixtures

  test "a change awaiting approval is an item with what changed; deciding it resolves it" do
    c = ProviderChangeFixtures.setup_contact()

    assert {:ok, _reservation} =
             ProviderChangeFixtures.advance(c, 2, %{
               "starts_at" => ProviderChangeFixtures.shift(c.baseline["starts_at"], 60),
               "ends_at" => ProviderChangeFixtures.shift(c.baseline["ends_at"], 60)
             })

    assert [item] = ProviderChangeAttention.items(c.organization_id, c.mission_id)

    assert %{
             source: "provider_change",
             conflict: "approval_required",
             state: "open",
             provider_reservation_id: reservation_id,
             provider_change: %{proposal_hash: hash, provider_revision: 2, fields: fields}
           } = item

    assert reservation_id == c.reservation.provider_reservation_id

    assert Enum.any?(
             fields,
             &(&1.field == "starts_at" and &1.label == "AOS" and is_binary(&1.after_json))
           )

    assert %{open: 1} = ProviderChangeAttention.counts(c.organization_id, c.mission_id)

    assert {:ok, %{issues: issues}} = Issues.load(c.admin_scope, c.mission_id)
    assert Enum.any?(issues, &(&1.source == "provider_change"))

    assert {:ok, _approved} =
             ProviderChangeApprovals.approve(c.admin_scope, item.id, hash, "Inside the plan")

    assert [] = ProviderChangeAttention.items(c.organization_id, c.mission_id)
    since = DateTime.add(DateTime.utc_now(), -60)

    assert [
             %{
               id: id,
               action: "approved",
               resolved_by: %{"kind" => "user"},
               note: "Inside the plan"
             }
           ] =
             ProviderChangeAttention.resolved_since(c.organization_id, c.mission_id, since)

    assert id == item.id

    after_window = DateTime.add(c.reservation.ends_at, 3_600)

    assert {:ok, 0} =
             ProviderReservationChanges.expire_ended(c.organization_id, now: after_window)

    assert {:ok, %{lifecycle_state: :approved}} =
             ProviderReservationChanges.fetch(c.organization_id, id)
  end

  describe "a pass that has ended (L14 expiry)" do
    test "a pending change leaves Now and the reconciler closes it for history and audit" do
      c = ended_pass()

      assert {:ok, _reservation} =
               ProviderChangeFixtures.advance(c, 2, %{
                 "starts_at" => ProviderChangeFixtures.shift(c.baseline["starts_at"], 60),
                 "ends_at" => ProviderChangeFixtures.shift(c.baseline["ends_at"], 60)
               })

      assert [] = ProviderChangeAttention.items(c.organization_id, c.mission_id)
      assert %{open: 0} = ProviderChangeAttention.counts(c.organization_id, c.mission_id)

      assert [%{provider_change: %{state: "pending_approval", expired: true} = change}] =
               ProviderChangeAttention.pass_items(c.organization_id, c.mission_id)

      assert {:error, :provider_change_expired} =
               ProviderChangeApprovals.approve(
                 c.admin_scope,
                 change.id,
                 change.proposal_hash,
                 "Late"
               )

      assert {:error, :provider_change_expired} =
               ProviderChangeApprovals.reject(
                 c.admin_scope,
                 change.id,
                 change.proposal_hash,
                 "Late"
               )

      assert [%{id: id, expired: true, resolution: nil}] =
               ProviderChangeAttention.pass_history(
                 c.organization_id,
                 c.mission_id,
                 c.reservation.provider_reservation_id
               )

      assert id == change.id

      now = DateTime.utc_now()

      assert {:ok, _summary} =
               ProviderReservationReconciler.reconcile_due(c.organization_id,
                 mission_id: c.mission_id,
                 now: now,
                 limit: 0
               )

      assert [] = ProviderChangeAttention.pass_items(c.organization_id, c.mission_id)
      assert {:ok, stored} = ProviderReservationChanges.fetch(c.organization_id, id)
      assert stored.lifecycle_state == :expired_undecided
      assert DateTime.compare(stored.decided_at, now) == :eq
      assert stored.decision_document["reason"] == "pass_window_ended"

      assert [
               %{
                 id: ^id,
                 state: "expired_undecided",
                 resolution: %{action: "expired_undecided", by: %{"kind" => "system"}, at: ^now},
                 fields: fields
               }
             ] =
               ProviderChangeAttention.pass_history(
                 c.organization_id,
                 c.mission_id,
                 c.reservation.provider_reservation_id
               )

      assert Enum.any?(fields, &(&1.field == "starts_at"))

      assert [%{actor_document: %{"kind" => "system"}} = entry] =
               ProviderAudit.list_entries(c.organization_id,
                 provider_change_id: id,
                 actions: ["provider_change.expired_undecided"]
               )

      assert entry.references.provider_reservation_id == stored.provider_reservation_id
      assert entry.current_document == stored.after_snapshot_document
      assert entry.recorded_at == now

      assert {:ok, %{resolved: resolved}} = Issues.load(c.admin_scope, c.mission_id, now: now)

      assert [%{key: ^id, action: "expired_undecided", resolved_by: %{"kind" => "system"}}] =
               Enum.filter(resolved, &(&1.source == "provider_change"))

      assert {:ok, %{resolved: later}} =
               Issues.load(c.admin_scope, c.mission_id, now: DateTime.add(now, 61))

      refute Enum.any?(later, &(&1.key == id))
      assert {:ok, 0} = ProviderReservationChanges.expire_ended(c.organization_id, now: now)
    end

    test "an unacknowledged change expires at the booked window end" do
      c = ended_pass()

      assert {:ok, reservation} =
               ProviderChangeFixtures.advance(c, 2, %{
                 "status" => "canceled",
                 "extensions" => %{"provider_change" => %{"effective" => true}}
               })

      assert [] = ProviderChangeAttention.items(c.organization_id, c.mission_id)

      assert [%{id: id, provider_change: %{expired: true, proposal_hash: hash}}] =
               ProviderChangeAttention.pass_items(c.organization_id, c.mission_id)

      assert %{id: ^id} = ProviderChangeAttention.item(c.organization_id, c.mission_id, id)

      assert {:error, :provider_change_expired} =
               ProviderChangeApprovals.acknowledge(
                 c.admin_scope,
                 id,
                 hash,
                 "Seen after the pass"
               )

      assert {:ok, 0} =
               ProviderReservationChanges.expire_ended(c.organization_id,
                 now: DateTime.add(reservation.ends_at, -1, :microsecond)
               )

      assert {:ok, 1} =
               ProviderReservationChanges.expire_ended(c.organization_id,
                 now: reservation.ends_at
               )

      assert {:ok, %{lifecycle_state: :expired_undecided}} =
               ProviderReservationChanges.fetch(c.organization_id, id)
    end
  end

  # A pass that ended an hour ago (ten minutes long).
  defp ended_pass do
    starts_at =
      DateTime.utc_now()
      |> DateTime.add(-70, :minute)
      |> DateTime.truncate(:second)
      |> Map.put(:microsecond, {0, 6})

    ProviderChangeFixtures.setup_contact(%{}, starts_at: starts_at)
  end
end
