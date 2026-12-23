defmodule Cadence.Contacts.Bookings.ReservationScansPlanTest do
  @moduledoc """
  QA-CPB01: the two reads the reservation reconciler makes every cycle for every organization
  (`ProviderReservations.list_due_for_reconciliation/2` and the lost-reservation scan of
  `ReservationContactRepair`) are served by the partial index on the lost states, not by the
  mission-wide window index.

  The proof is EXPLAIN (ANALYZE) on a synthetic mission, inside the test's transaction: the table
  holds many ended reservations, hundreds that have not ended and are not lost (the rows the old
  plan read and discarded), and a few lost ones. The statements are captured from the real calls.
  The plan is compared with and without the index (dropped inside the transaction, so nothing
  outlives the test); the answers are equal. No time is measured: the plan's shape and the rows it
  throws away are what is asserted. Without the index the planner reads the mission's lost-state
  rows through the state index, or every reservation that has not ended through the window index
  (which it picks depends on the table's statistics), and discards what the predicates reject.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Contacts.Bookings.{ProviderReservations, ReservationContactRepair}
  alias Cadence.ContactScheduleFixtures
  alias Cadence.Platform.Repo

  @index "provider_reservations_lost_window_idx"
  @now ~U[2026-12-18 12:00:00.000000Z]

  # What the aged mission looks like: many ended, a few hundred that have not, a few lost (the
  # failed ones that ended long ago are what the state index cannot skip).
  @ended 5_000
  @future_not_lost 400
  @failed_future 5
  @failed_ended 100

  setup do
    c = ContactScheduleFixtures.setup_schedule()
    insert!(c, "completed", @ended, -3_600 * 24, "past")
    insert!(c, "completed", @future_not_lost, 3_600, "future")
    insert!(c, "failed", @failed_ended, -3_600 * 24, "failed-past", cadence_side: true)
    insert!(c, "failed", @failed_future, 3_600, "failed-future", cadence_side: true)
    insert!(c, "canceled", 3, 3_600, "canceled-future")
    Repo.query!("ANALYZE contacts.provider_reservations")

    # The shape asserted is which index serves each read, so the sequential scan is taken off the
    # table (inside this transaction): on a test database whose table the suites have bloated with
    # dead rows (autovacuum not yet run) the planner reads the small live set sequentially and the
    # test failed on the plan, not on the indexes (MS2, BUG-MS2-1).
    Repo.query!("SET LOCAL enable_seqscan = off")
    c
  end

  # `count` reservations whose window ends `ends_in` seconds from @now (spread over a day).
  defp insert!(c, state, count, ends_in, prefix, opts \\ []) do
    error =
      if opts[:cadence_side],
        do: %{"value" => %{"source" => "provider_reservation_reconciler"}},
        else: %{}

    Repo.query!(
      """
      INSERT INTO contacts.provider_reservations
        (provider_reservation_id, organization_id, mission_id, provider_profile_id,
         provider_profile_version, scheduled_contact_id, provider_opportunity_ref, idempotency_key,
         lifecycle_state, spacecraft_id, provider_spacecraft_ref, starts_at, ends_at,
         last_error_document, inserted_at, updated_at, provider_id, provider_version,
         transport_id, transport_version, pass_phase, delivery_state)
      SELECT $1::text || '-' || n, $2::text, $3::text, 'profile', 1, 'no-contact', 'opportunity',
             $1::text || '-' || n,
             $4, $9::text, 'ref',
             $5::timestamp + make_interval(secs => ($6::int + (n % 86400) - 480)::float8),
             $5::timestamp + make_interval(secs => ($6::int + (n % 86400))::float8),
             $7::jsonb, $5::timestamp, $5::timestamp, $10::text, $11::int, $12::text, $13::int, 'scheduled', 'pending'
      FROM generate_series(1, $8) AS n
      """,
      [
        prefix,
        c.organization_id,
        c.mission_id,
        state,
        DateTime.to_naive(@now),
        ends_in,
        error,
        count,
        c.spacecraft.spacecraft_id,
        c.provider.provider_id,
        c.provider.version,
        c.transport.transport_id,
        c.transport.version
      ]
    )
  end

  # The statements the two reads send, captured from the real calls.
  defp captured_statements(c) do
    me = self()
    ref = make_ref()
    handler = {__MODULE__, ref}

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, meta, _config ->
        if meta.query =~ ~s(FROM "contacts"."provider_reservations"),
          do: send(me, {ref, {meta.query, meta.params}})
      end,
      nil
    )

    try do
      due =
        ProviderReservations.list_due_for_reconciliation(c.organization_id,
          now: @now,
          due_before: DateTime.add(@now, -5, :second)
        )

      :ok = ReservationContactRepair.sweep(c.organization_id, now: @now)
      {due, drain(ref, [])}
    after
      :telemetry.detach(handler)
    end
  end

  defp drain(ref, acc) do
    receive do
      {^ref, statement} -> drain(ref, [statement | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # Every node of the plan.
  defp nodes(%{"Plans" => children} = node), do: [node | Enum.flat_map(children, &nodes/1)]
  defp nodes(node), do: [node]

  defp plan(sql, params) do
    [[[%{"Plan" => root}]]] =
      Repo.query!("EXPLAIN (ANALYZE, FORMAT JSON) " <> sql, params).rows

    nodes(root)
  end

  # `{index names used, rows the reservation scans threw away}`.
  defp shape(statements) do
    nodes = Enum.flat_map(statements, fn {sql, params} -> plan(sql, params) end)

    used =
      nodes
      |> Enum.map(& &1["Index Name"])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.sort()

    removed =
      nodes
      |> Enum.filter(&(&1["Relation Name"] == "provider_reservations"))
      |> Enum.map(
        &(Map.get(&1, "Rows Removed by Filter", 0) +
            Map.get(&1, "Rows Removed by Index Recheck", 0))
      )
      |> Enum.sum()

    {used, removed}
  end

  test "the scans read the lost reservations through the partial index and discard nothing", c do
    {due, statements} = captured_statements(c)

    # The reads: the poll's (the failed ones a Cadence check recorded, not ended) and the scan's.
    assert length(statements) >= 2

    assert Enum.sort(Enum.map(due, & &1.lifecycle_state)) ==
             List.duplicate(:failed, @failed_future)

    {used, removed} = shape(statements)
    assert @index in used
    refute "provider_reservations_window_end_idx" in used

    # Rows the plans read and threw away: a handful (the canceled ones the poll's index also holds).
    assert removed < @failed_ended
  end

  test "without the index the same reads discard the lost rows that ended, and answer the same",
       c do
    {due, statements} = captured_statements(c)

    Repo.query!("DROP INDEX contacts.#{@index}")
    {due_without, statements_without} = captured_statements(c)
    {used, removed} = shape(statements_without)

    assert Enum.map(due_without, & &1.provider_reservation_id) |> Enum.sort() ==
             Enum.map(due, & &1.provider_reservation_id) |> Enum.sort()

    assert length(statements_without) == length(statements)
    refute @index in used
    assert removed >= @failed_ended
  end
end
