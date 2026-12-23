defmodule Cadence.ContactPlanning.Plans.ContactPlansTest do
  use Cadence.DataCase, async: false

  import Ecto.Query

  alias Cadence.ContactPlanning.ContactRequirements.ContactRequirements
  alias Cadence.ContactPlanning.Planner.Planner
  alias Cadence.ContactPlanning.Plans.ContactPlans
  alias Cadence.ContactPlanning.Plans.Store.ContactPlanOpportunityRefRow
  alias Cadence.ContactPlanning.Plans.Store.ContactPlanRow
  alias Cadence.ContactPlanning.Plans.Store.ContactPlanVersionRow
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Repo

  @organization_id "org-contact-plans"
  @mission_id "mission-contact-plans"
  @spacecraft_id "spacecraft-contact-plans"
  @now ~U[2026-07-16 20:00:00.000000Z]

  setup do
    %{organization: organization, mission: mission} =
      persist_mission_scope(@organization_id, @mission_id)

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(
               @organization_id,
               Spacecraft.new(%{
                 spacecraft_id: @spacecraft_id,
                 mission_id: mission.mission_id,
                 display_name: "Asteria"
               })
             )

    member_scope = scope(organization, :member)

    assert {:ok, requirement, requirement_version} =
             ContactRequirements.create(
               member_scope,
               @mission_id,
               requirement_attrs(),
               now: @now
             )

    assert {:ok, planning} =
             Planner.run(
               member_scope,
               @mission_id,
               requirement.contact_requirement_id,
               requirement_version.version,
               now: @now,
               list_routes: fn _organization_id, _mission_id, _spacecraft_id ->
                 {:ok, %{routes: [route()], findings: []}}
               end,
               search_opportunities: fn _organization_id,
                                        _mission_id,
                                        _route_key,
                                        _window,
                                        _opts ->
                 {:ok,
                  %{
                    opportunities: [
                      opportunity("one", 3_600, 4_500),
                      opportunity("two", 7_200, 8_100)
                    ]
                  }}
               end
             )

    %{
      organization: organization,
      member_scope: member_scope,
      requirement: requirement,
      requirement_version: requirement_version,
      planning: planning
    }
  end

  test "creates an immutable draft from exact runs, requirements, and opportunity snapshots",
       context do
    [selected, rejected] = context.planning.snapshots

    assert {:ok, plan, version} =
             ContactPlans.create(
               context.member_scope,
               @mission_id,
               %{
                 planning_run_ids: [context.planning.run.contact_planning_run_id],
                 selected_snapshot_ids: [selected.contact_opportunity_snapshot_id],
                 rationale: "Prefer the earlier pass"
               },
               now: @now
             )

    assert plan.lifecycle_state == :draft
    assert plan.current_version == 1
    assert version.selected_snapshot_ids == [selected.contact_opportunity_snapshot_id]
    assert version.rejected_snapshot_ids == [rejected.contact_opportunity_snapshot_id]

    selected_ref =
      Repo.get_by!(ContactPlanOpportunityRefRow,
        contact_plan_id: plan.contact_plan_id,
        contact_opportunity_snapshot_id: selected.contact_opportunity_snapshot_id
      )

    assert {selected_ref.disposition, selected_ref.selection_order} == {"selected", 0}

    assert is_nil(
             Repo.get_by(ContactPlanOpportunityRefRow,
               contact_plan_id: plan.contact_plan_id,
               contact_opportunity_snapshot_id: rejected.contact_opportunity_snapshot_id
             )
           )

    assert version.requirement_refs_document == %{
             "requirements" => [
               %{
                 "id" => context.requirement.contact_requirement_id,
                 "version" => context.requirement_version.version
               }
             ]
           }

    assert version.planning_run_refs_document == %{
             "runs" => [context.planning.run.contact_planning_run_id]
           }

    assert version.coverage_document["satisfied"]
    assert version.conflict_document == %{"clear" => true, "items" => []}
    assert version.unsatisfied_document["clear"]
    assert version.content_sha256 =~ ~r/\A[0-9a-f]{64}\z/

    refute get_in(version.policy_snapshot_document, [
             "selections",
             Access.at(0),
             "route_binding",
             "client"
           ])

    assert {:ok, ^plan, ^version} =
             ContactPlans.fetch(@organization_id, @mission_id, plan.contact_plan_id)

    assert ContactPlans.selected_snapshots(
             @organization_id,
             @mission_id,
             plan.contact_plan_id,
             1
           ) == [selected]
  end

  test "versioning is deterministic, preserves history, and rejects stale edits", context do
    [first, second] = context.planning.snapshots

    assert {:ok, plan, version_one} = create_plan(context, [first])

    assert {:ok, plan_two, version_two} =
             ContactPlans.version(
               context.member_scope,
               @mission_id,
               plan.contact_plan_id,
               1,
               %{
                 selected_snapshot_ids: [second.contact_opportunity_snapshot_id],
                 rationale: "Use the later pass"
               },
               now: DateTime.add(@now, 1, :second)
             )

    assert plan_two.current_version == 2
    assert version_two.version == 2
    assert version_two.selected_snapshot_ids == [second.contact_opportunity_snapshot_id]
    refute version_two.content_sha256 == version_one.content_sha256

    assert [^version_two, ^version_one] =
             ContactPlans.list_versions(@organization_id, @mission_id, plan.contact_plan_id)

    assert {:error, :stale_contact_plan_version} =
             ContactPlans.version(
               context.member_scope,
               @mission_id,
               plan.contact_plan_id,
               1,
               %{rationale: "Stale editor"}
             )
  end

  test "a pending proposal can be revised back to draft but committed states cannot be edited",
       context do
    [selected | _rest] = context.planning.snapshots
    assert {:ok, plan, _version} = create_plan(context, [selected])

    assert {:ok, pending} =
             ContactPlans.submit(
               context.member_scope,
               @mission_id,
               plan.contact_plan_id,
               1,
               "Ready for review",
               now: @now
             )

    assert pending.lifecycle_state == :pending_approval

    assert {:ok, draft, version_two} =
             ContactPlans.version(
               context.member_scope,
               @mission_id,
               plan.contact_plan_id,
               1,
               %{rationale: "Addressed reviewer note"},
               now: DateTime.add(@now, 1, :second)
             )

    assert draft.lifecycle_state == :draft
    assert version_two.version == 2

    ContactPlanRow
    |> Repo.get!(plan.contact_plan_id)
    |> ContactPlanRow.projection_changeset(%{
      current_version: 2,
      lifecycle_state: "approved",
      lifecycle_changed_by: context.member_scope.user.user_id,
      lifecycle_changed_at: DateTime.add(@now, 2, :second),
      lifecycle_reason: "test commitment",
      approved_version: 2,
      approved_at: DateTime.add(@now, 2, :second),
      approved_by: context.member_scope.user.user_id
    })
    |> Repo.update!()

    assert {:error, :contact_plan_not_editable} =
             ContactPlans.version(
               context.member_scope,
               @mission_id,
               plan.contact_plan_id,
               2,
               %{rationale: "Mutation after commitment"}
             )
  end

  test "rejects selected snapshots that are outside the exact referenced runs", context do
    %{organization: foreign_organization, mission: foreign_mission} =
      persist_mission_scope("org-contact-plans-foreign", "mission-contact-plans-foreign")

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(
               foreign_organization.organization_id,
               Spacecraft.new(%{
                 spacecraft_id: "spacecraft-contact-plans-foreign",
                 mission_id: foreign_mission.mission_id,
                 display_name: "Foreign"
               })
             )

    foreign_scope = scope(foreign_organization, :member)

    assert {:ok, foreign_requirement, foreign_version} =
             ContactRequirements.create(
               foreign_scope,
               foreign_mission.mission_id,
               requirement_attrs(%{spacecraft_id: "spacecraft-contact-plans-foreign"}),
               now: @now
             )

    assert {:ok, foreign_planning} =
             Planner.run(
               foreign_scope,
               foreign_mission.mission_id,
               foreign_requirement.contact_requirement_id,
               foreign_version.version,
               now: @now,
               list_routes: fn _organization_id, _mission_id, spacecraft_id ->
                 {:ok, %{routes: [route(%{spacecraft_id: spacecraft_id})], findings: []}}
               end,
               search_opportunities: fn _, _, _, _, _ ->
                 {:ok, %{opportunities: [opportunity("foreign", 3_600, 4_500)]}}
               end
             )

    [foreign_snapshot] = foreign_planning.snapshots

    assert {:error, :contact_plan_snapshot_not_in_referenced_runs} =
             ContactPlans.create(context.member_scope, @mission_id, %{
               planning_run_ids: [context.planning.run.contact_planning_run_id],
               selected_snapshot_ids: [foreign_snapshot.contact_opportunity_snapshot_id]
             })
  end

  test "allows an unsatisfied draft while making the shortfall explicit", context do
    assert {:ok, requirement, version} =
             ContactRequirements.version(
               context.member_scope,
               @mission_id,
               context.requirement.contact_requirement_id,
               1,
               %{contact_count: 2},
               now: DateTime.add(@now, 1, :second)
             )

    assert {:ok, planning} =
             Planner.run(
               context.member_scope,
               @mission_id,
               requirement.contact_requirement_id,
               version.version,
               now: @now,
               list_routes: fn _, _, _ -> {:ok, %{routes: [route()], findings: []}} end,
               search_opportunities: fn _, _, _, _, _ ->
                 {:ok, %{opportunities: [opportunity("only", 3_600, 4_500)]}}
               end
             )

    [selected] = planning.snapshots

    assert {:ok, _plan, proposal} =
             ContactPlans.create(context.member_scope, @mission_id, %{
               planning_run_ids: [planning.run.contact_planning_run_id],
               selected_snapshot_ids: [selected.contact_opportunity_snapshot_id],
               rationale: "Record the best currently available partial coverage"
             })

    refute proposal.coverage_document["satisfied"]
    refute proposal.unsatisfied_document["clear"]

    assert get_in(proposal.unsatisfied_document, [
             "requirements",
             Access.at(0),
             "hard_failures",
             Access.at(0),
             "code"
           ]) ==
             "contact_count_not_met"
  end

  defp create_plan(context, selected) do
    ContactPlans.create(
      context.member_scope,
      @mission_id,
      %{
        planning_run_ids: [context.planning.run.contact_planning_run_id],
        selected_snapshot_ids: Enum.map(selected, & &1.contact_opportunity_snapshot_id),
        rationale: "Plan proposal"
      },
      now: @now
    )
  end

  defp route(overrides \\ %{}) do
    Map.merge(
      %{
        route_key: "route-contact-plan",
        spacecraft_id: @spacecraft_id,
        provider_spacecraft_ref: "SC-plan",
        source_endpoint_id: "source-plan",
        routing_rule_id: "routing-plan",
        link_assignment_id: "link-plan",
        path_template_id: "path-plan",
        path_template_version: 1,
        transport_id: "transport-plan",
        transport_version: 2,
        provider_id: "provider-plan",
        provider_version: 3,
        provider_account_id: "account-plan",
        provider_account_version: 4,
        provider_account_grant_id: "grant-plan",
        provider_account_grant_version: 5,
        provider_profile_id: "runtime-plan",
        provider_profile_version: 6,
        service_profile_ref: %{"id" => "service-downlink", "version" => 7},
        delivery_profile_ref: %{"id" => "delivery-cadence", "version" => 8},
        delivery_policy_document: %{"mode" => "approval_required", "version" => 1},
        provider_display_name: "Plan Provider",
        service_display_name: "Realtime downlink",
        delivery_display_name: "Cadence primary",
        route_display_name: "Plan Route",
        client: ContactPlansTest.FakeClient
      },
      overrides
    )
  end

  defp opportunity(suffix, starts_offset, ends_offset) do
    %{
      "id" => "opportunity-#{suffix}",
      "spacecraft_ref" => "SC-plan",
      "ground_station_ref" => "station-plan",
      "antenna_or_service_pool_ref" => "pool-plan",
      "service_profile_ref" => "service-downlink",
      "starts_at" => iso(starts_offset),
      "ends_at" => iso(ends_offset),
      "expires_at" => iso(18_000),
      "availability" => "available",
      "estimated_capacity" => %{"bytes" => 2_000_000_000},
      "synthetic" => true,
      "extensions" => %{
        "orbit_readiness" => %{"status" => "current", "valid_until" => iso(28_800)}
      }
    }
  end

  defp requirement_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        spacecraft_id: @spacecraft_id,
        service_direction: :downlink,
        contact_intent: "payload_downlink",
        earliest_start: DateTime.add(@now, 3_600, :second),
        latest_end: DateTime.add(@now, 28_800, :second),
        success_measure: :minimum_data_volume,
        minimum_duration_seconds: 600,
        preferred_duration_seconds: 900,
        minimum_data_volume_bytes: 1_500_000_000,
        contact_count: 1,
        minimum_separation_seconds: 0,
        priority: :high,
        provider_constraints_document: %{"allowed" => [], "excluded" => []},
        station_constraints_document: %{"allowed" => [], "excluded" => []},
        policy_constraints_document: %{},
        approval_policy_document: %{"mode" => "manual"},
        rationale: "Downlink recorder",
        metadata: %{}
      },
      overrides
    )
  end

  defp totals(row),
    do: %{
      passes: row.passes,
      starts_at: row.starts_at,
      ends_at: row.ends_at,
      minutes: div(row.seconds, 60)
    }

  test "list_summaries reads each plan's pass totals as the per-plan reads give them",
       context do
    run_id = context.planning.run.contact_planning_run_id
    [first, second] = Enum.map(context.planning.snapshots, & &1.contact_opportunity_snapshot_id)

    create = fn ids ->
      {:ok, plan, _version} =
        ContactPlans.create(
          context.member_scope,
          @mission_id,
          %{planning_run_ids: [run_id], selected_snapshot_ids: ids, rationale: "Totals"},
          now: @now
        )

      plan
    end

    both = create.([first, second])
    none = create.([])

    rows = ContactPlans.list_summaries(@organization_id, @mission_id)
    assert length(rows) == 2

    for row <- rows do
      stats = totals(row)

      passes =
        ContactPlans.selected_snapshots(
          @organization_id,
          @mission_id,
          row.contact_plan_id,
          row.version
        )

      assert stats.passes == length(passes)

      assert stats.starts_at ==
               passes |> Enum.map(& &1.starts_at) |> Enum.min(DateTime, fn -> nil end)

      assert stats.ends_at ==
               passes |> Enum.map(& &1.ends_at) |> Enum.max(DateTime, fn -> nil end)

      assert stats.minutes ==
               passes
               |> Enum.map(&DateTime.diff(&1.ends_at, &1.starts_at))
               |> Enum.sum()
               |> div(60)
    end

    assert rows |> Enum.find(&(&1.contact_plan_id == both.contact_plan_id)) |> totals() ==
             %{
               passes: 2,
               starts_at: DateTime.add(@now, 3_600),
               ends_at: DateTime.add(@now, 8_100),
               minutes: 30
             }

    assert rows |> Enum.find(&(&1.contact_plan_id == none.contact_plan_id)) |> totals() ==
             %{passes: 0, starts_at: nil, ends_at: nil, minutes: 0}

    # The window and the limit apply in SQL: a plan without passes is outside any window.
    day =
      DateTime.new!(DateTime.to_date(DateTime.add(@now, 3_600)), ~T[00:00:00.000000], "Etc/UTC")

    assert [%{contact_plan_id: id}] =
             ContactPlans.list_summaries(@organization_id, @mission_id,
               window: {day, DateTime.add(day, 86_400)}
             )

    assert id == both.contact_plan_id

    assert [] ==
             ContactPlans.list_summaries(@organization_id, @mission_id,
               window: {DateTime.add(day, 86_400), DateTime.add(day, 172_800)}
             )

    assert [_one] = ContactPlans.list_summaries(@organization_id, @mission_id, limit: 1)
  end

  # R59 (DEC-R59-1): the totals stored with a version equal R41's aggregate over the refs (the
  # count, the first start, the last end and the whole seconds of its selected and locked passes),
  # for a version with both kinds, for a later version that drops one, and for a version with none.
  test "list_summaries reads the totals stored with the version, as the refs give them",
       context do
    run_id = context.planning.run.contact_planning_run_id
    [first, second] = Enum.map(context.planning.snapshots, & &1.contact_opportunity_snapshot_id)

    {:ok, mixed, _version} =
      ContactPlans.create(
        context.member_scope,
        @mission_id,
        %{
          planning_run_ids: [run_id],
          selected_snapshot_ids: [first],
          locked_snapshot_ids: [second],
          rationale: "Mixed"
        },
        now: @now
      )

    {:ok, dropped, _version} =
      ContactPlans.create(
        context.member_scope,
        @mission_id,
        %{
          planning_run_ids: [run_id],
          selected_snapshot_ids: [first],
          locked_snapshot_ids: [second],
          rationale: "Dropped"
        },
        now: @now
      )

    {:ok, _plan, _version} =
      ContactPlans.version(
        context.member_scope,
        @mission_id,
        dropped.contact_plan_id,
        1,
        %{selected_snapshot_ids: [second], locked_snapshot_ids: []},
        now: @now
      )

    {:ok, empty, _version} =
      ContactPlans.create(
        context.member_scope,
        @mission_id,
        %{planning_run_ids: [run_id], selected_snapshot_ids: [], rationale: "Empty"},
        now: @now
      )

    rows = ContactPlans.list_summaries(@organization_id, @mission_id)
    assert length(rows) == 3

    for row <- rows do
      %{rows: [[passes, starts_at, ends_at, seconds]]} =
        Repo.query!(
          """
          SELECT count(*), min(s.starts_at), max(s.ends_at),
                 coalesce(sum(floor(extract(epoch from s.ends_at - s.starts_at)))::bigint, 0)
            FROM contact_planning.contact_plan_opportunity_refs r
            JOIN contact_planning.contact_opportunity_snapshots s
              ON s.contact_opportunity_snapshot_id = r.contact_opportunity_snapshot_id
           WHERE r.contact_plan_id = $1 AND r.contact_plan_version = $2
             AND r.disposition IN ('selected', 'locked')
          """,
          [row.contact_plan_id, row.version]
        )

      assert totals(row) == %{
               passes: passes,
               starts_at: starts_at && DateTime.from_naive!(starts_at, "Etc/UTC"),
               ends_at: ends_at && DateTime.from_naive!(ends_at, "Etc/UTC"),
               minutes: div(seconds, 60)
             }
    end

    stats = fn plan ->
      rows |> Enum.find(&(&1.contact_plan_id == plan.contact_plan_id)) |> totals()
    end

    assert stats.(mixed).passes == 2
    assert stats.(dropped).passes == 1
    assert stats.(dropped).starts_at == DateTime.add(@now, 7_200)
    assert stats.(empty) == %{passes: 0, starts_at: nil, ends_at: nil, minutes: 0}
  end

  # R63: the list reads columns, not the version's documents. What it says of a version (the counts
  # of its conflicts, unsatisfied requirements and locked passes, whether it is clear, and the
  # requirement refs of a plan still open) equals what the whole version's documents say.
  test "list_summaries says what the whole version says, without reading its documents",
       context do
    run_id = context.planning.run.contact_planning_run_id
    [first, second] = Enum.map(context.planning.snapshots, & &1.contact_opportunity_snapshot_id)

    create = fn attrs ->
      {:ok, plan, _version} =
        ContactPlans.create(
          context.member_scope,
          @mission_id,
          Map.merge(%{planning_run_ids: [run_id], rationale: "Summary"}, attrs),
          now: @now
        )

      plan
    end

    open = create.(%{selected_snapshot_ids: [first], locked_snapshot_ids: [second]})
    booked = create.(%{selected_snapshot_ids: [first, second]})

    Repo.update_all(
      from(p in ContactPlanRow, where: p.contact_plan_id == ^booked.contact_plan_id),
      set: [lifecycle_state: "canceled"]
    )

    Repo.update_all(
      from(v in ContactPlanVersionRow, where: v.contact_plan_id == ^open.contact_plan_id),
      set: [
        conflict_document: %{
          "value" => %{"items" => [%{"code" => "overlap"}, %{"code" => "overlap"}]}
        },
        unsatisfied_document: %{
          "value" => %{"clear" => false, "requirements" => [%{"id" => "r"}]}
        }
      ]
    )

    rows = ContactPlans.list_summaries(@organization_id, @mission_id)
    assert length(rows) == 2

    for {plan, version} <- ContactPlans.list(@organization_id, @mission_id) do
      row = Enum.find(rows, &(&1.contact_plan_id == plan.contact_plan_id))

      assert row.lifecycle_state == plan.lifecycle_state
      assert row.created_by == plan.created_by
      assert row.updated_at == plan.updated_at
      assert row.version == version.version
      assert row.version_created_by == version.created_by
      assert row.conflicts == length(version.conflict_document["items"])
      assert row.unsatisfied == length(version.unsatisfied_document["requirements"])
      assert row.clear == (version.unsatisfied_document["clear"] == true)
      assert row.locked == length(version.locked_snapshot_ids)

      # Only a plan still open carries its refs (supersession reads them); others none.
      if plan.lifecycle_state in [:draft, :pending_approval],
        do: assert(row.requirement_refs == version.requirement_refs_document["requirements"]),
        else: assert(is_nil(row.requirement_refs))
    end

    open_row = Enum.find(rows, &(&1.contact_plan_id == open.contact_plan_id))

    assert {open_row.conflicts, open_row.unsatisfied, open_row.clear, open_row.locked} ==
             {2, 1, false, 1}

    refute Map.has_key?(open_row, :coverage_document)
    refute Map.has_key?(open_row, :policy_snapshot_document)
  end

  test "bookable_snapshot_ids are the selected passes in order, not the locked ones", context do
    [first, second] = Enum.map(context.planning.snapshots, & &1.contact_opportunity_snapshot_id)

    {:ok, plan, _version} =
      ContactPlans.create(
        context.member_scope,
        @mission_id,
        %{
          planning_run_ids: [context.planning.run.contact_planning_run_id],
          selected_snapshot_ids: [second],
          locked_snapshot_ids: [first],
          rationale: "Bookable"
        },
        now: @now
      )

    assert [^second] =
             ContactPlans.bookable_snapshot_ids(
               @organization_id,
               @mission_id,
               plan.contact_plan_id,
               1
             )

    assert [%{contact_opportunity_snapshot_id: ^second} | _] =
             ContactPlans.selected_expiries(
               @organization_id,
               @mission_id,
               plan.contact_plan_id,
               1
             )
             |> Enum.sort_by(&(&1.contact_opportunity_snapshot_id != second))

    assert [%{contact_opportunity_snapshot_id: ^first}] =
             ContactPlans.selected_snapshots_among(
               @organization_id,
               @mission_id,
               plan.contact_plan_id,
               1,
               [first]
             )
  end

  test "selected_snapshots_page pages selected_snapshots in order and count_ matches", context do
    [first, second] = Enum.map(context.planning.snapshots, & &1.contact_opportunity_snapshot_id)

    {:ok, plan, _version} =
      ContactPlans.create(
        context.member_scope,
        @mission_id,
        %{
          planning_run_ids: [context.planning.run.contact_planning_run_id],
          selected_snapshot_ids: [second, first],
          rationale: "Paging"
        },
        now: @now
      )

    args = [@organization_id, @mission_id, plan.contact_plan_id, 1]
    all = apply(ContactPlans, :selected_snapshots, args)
    assert length(all) == 2
    assert apply(ContactPlans, :selected_snapshot_count, args) == 2

    pages =
      for offset <- [0, 1, 2],
          do: apply(ContactPlans, :selected_snapshots_page, args ++ [offset, 1])

    assert Enum.concat(pages) == all
    assert [[_], [_], []] = pages
    assert apply(ContactPlans, :selected_snapshots_page, args ++ [0, 5]) == all
  end

  defp scope(organization, role) do
    user =
      User.new(%{
        user_id: "contact-plans-user-#{role}-#{organization.organization_id}",
        email: "contact-plans-#{role}-#{organization.organization_id}@example.test",
        display_name: "Contact Planner #{role}"
      })

    membership =
      OrganizationMembership.new(%{
        user_id: user.user_id,
        organization_id: organization.organization_id,
        role: role
      })

    Scope.new(%{
      user: user,
      organization_id: organization.organization_id,
      organization: organization,
      organization_membership: membership
    })
  end

  defp iso(offset), do: DateTime.add(@now, offset, :second) |> DateTime.to_iso8601()
end
