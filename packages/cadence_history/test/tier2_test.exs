defmodule Cadence.History.Tier2Test do
  @moduledoc """
  The tier 2 recipe (planning, reservation changes, provider events, configuration, group events) hangs
  together: ids a row names exist in the rows it names them from, times follow causes, and the
  schedule numbers revisions without gaps. Pure, so `async: true`.
  """
  use ExUnit.Case, async: true

  alias Cadence.History.{ConfigRows, Context, Profile, World}

  @root Path.expand("../../..", __DIR__)

  setup_all do
    profile = Profile.with_days(Profile.load!(Path.join(@root, "dev/aged/profile.json")), 9)
    ctx = Context.fixture(8, ~N[2026-11-18 00:00:00], ~N[2026-11-26 20:00:00])
    tables = World.merge(for d <- 0..8, do: World.day(profile, ctx, d).tables)
    %{profile: profile, ctx: ctx, t: tables}
  end

  defp ids(rows, key), do: MapSet.new(rows, &Map.fetch!(&1, key))

  test "every plan item books a reservation and every ref names a snapshot", %{t: t} do
    reservations = ids(t["contacts.provider_reservations"], :provider_reservation_id)

    snapshots =
      ids(t["contact_planning.contact_opportunity_snapshots"], :contact_opportunity_snapshot_id)

    items = t["contact_planning.contact_plan_execution_items"]

    assert items != []
    assert Enum.all?(items, &MapSet.member?(reservations, &1.provider_reservation_id))
    assert Enum.all?(items, &MapSet.member?(snapshots, &1.contact_opportunity_snapshot_id))

    assert length(items) == length(t["contact_planning.contact_plan_opportunity_refs"])

    assert length(t["contact_planning.contact_plans"]) ==
             length(t["contact_planning.contact_plan_approvals"])
  end

  test "a reservation's closed marker is its pass result's close time (QA-MS304)", %{t: t} do
    closed =
      Map.new(t["contacts.contact_pass_results"], &{&1.provider_reservation_id, &1.closed_at})

    reservations = t["contacts.provider_reservations"]

    assert reservations != []
    assert Enum.all?(reservations, &(&1.pass_closed_at == closed[&1.provider_reservation_id]))
  end

  test "a snapshot's opportunity is its reservation's, and a plan is made before its items run",
       %{t: t} do
    refs = Map.new(t["contacts.provider_reservations"], &{&1.provider_opportunity_ref, &1})

    assert Enum.all?(
             t["contact_planning.contact_opportunity_snapshots"],
             &Map.has_key?(refs, &1.provider_opportunity_ref)
           )

    approved =
      Map.new(t["contact_planning.contact_plan_approvals"], &{&1.contact_plan_id, &1.decided_at})

    for item <- t["contact_planning.contact_plan_execution_items"] do
      assert NaiveDateTime.compare(item.started_at, approved[item.contact_plan_id]) == :gt
      assert NaiveDateTime.compare(item.completed_at, item.started_at) != :lt
    end
  end

  test "a change belongs to a moved reservation and its approval to the change", %{t: t} do
    reservations = ids(t["contacts.provider_reservations"], :provider_reservation_id)
    changes = t["contacts.provider_reservation_changes"]
    assert changes != []
    assert Enum.all?(changes, &MapSet.member?(reservations, &1.provider_reservation_id))

    change_ids = ids(changes, :provider_reservation_change_id)

    assert Enum.all?(
             t["contacts.provider_change_approvals"],
             &MapSet.member?(change_ids, &1.provider_reservation_change_id)
           )

    evidence = ids(t["ground_network.provider_evidence"], :provider_evidence_id)
    assert Enum.all?(changes, &MapSet.member?(evidence, &1.provider_evidence_id))

    assert Enum.all?(
             t["ground_network.provider_event_inbox"],
             &MapSet.member?(evidence, &1.provider_evidence_id)
           )
  end

  test "revisions are numbered without gaps from the seed's and their entries add up", %{
    t: t,
    profile: profile,
    ctx: ctx
  } do
    numbers = t["fleet.mission_config_revisions"] |> Enum.map(& &1.revision_number) |> Enum.sort()
    assert numbers == Enum.to_list(5..(4 + length(numbers)))

    counts = Enum.frequencies_by(t["fleet.mission_config_revision_entries"], & &1.revision_number)

    assert Enum.all?(
             t["fleet.mission_config_revisions"],
             &(counts[&1.revision_number] == &1.entry_count)
           )

    schedule = ConfigRows.schedule(profile, ctx)
    assert Enum.count(schedule, &(&1.kind == :model)) == length(t["fleet.activation_executions"])
    assert Enum.count(schedule, &(&1.kind == :fleet)) in [2, 4]
  end

  test "a group's events name its group and every decided group has a submission and a GO", %{
    t: t
  } do
    groups = ids(t["commanding.command_groups"], :command_group_id)
    events = t["commanding.command_group_events"]
    assert Enum.all?(events, &MapSet.member?(groups, &1.command_group_id))

    by_kind = Enum.frequencies_by(events, & &1.kind)
    assert by_kind["submitted"] == MapSet.size(groups)
    assert by_kind["approved"] >= MapSet.size(groups) - 3

    requests = ids(t["commanding.command_requests"], :command_request_id)

    assert Enum.all?(
             t["commanding.command_approvals"],
             &MapSet.member?(requests, &1.command_request_id)
           )
  end
end
