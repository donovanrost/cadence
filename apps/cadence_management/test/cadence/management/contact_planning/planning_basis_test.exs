defmodule Cadence.Management.ContactPlanning.PlanningBasisTest do
  @moduledoc """
  `Management.ContactPlanning.planning_basis/3`: the policy version and requirements a planner
  works from, and what has drifted from its pins (Z1-S5b; it replaces control's own reads of the
  requirement and policy stores).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Management.ContactPlanning
  alias Cadence.Management.ContactPlanning.Contracts.PlanningBasis
  alias Cadence.Management.ContactRequirements.ContactRequirements
  alias Cadence.Management.PlanningPolicies.FleetPlanningPolicies
  alias Cadence.Management.Spacecraft
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.PolicyReviewer

  @organization_id "org-planning-basis"
  @mission_id "mission-planning-basis"
  @spacecraft_id "spacecraft-planning-basis"
  @now ~U[2026-07-17 04:00:00.000000Z]

  setup do
    %{organization: organization, mission: mission} =
      persist_mission_scope(@organization_id, @mission_id)

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(
               @organization_id,
               Spacecraft.new(%{
                 spacecraft_id: @spacecraft_id,
                 mission_id: mission.mission_id,
                 display_name: "Aurora Basis"
               })
             )

    admin_scope = scope(organization, :organization_admin)
    member_scope = scope(organization, :member)

    assert {:ok, policy, policy_version} =
             FleetPlanningPolicies.create(admin_scope, @mission_id, policy_attrs())

    assert {:ok, _active, ^policy_version, _approval} =
             FleetPlanningPolicies.approve(
               PolicyReviewer.reviewer(admin_scope),
               @mission_id,
               policy.fleet_planning_policy_id,
               policy_version.version,
               policy_version.content_sha256,
               "Fleet planning enabled"
             )

    assert {:ok, requirement, version} =
             ContactRequirements.create(member_scope, @mission_id, requirement_attrs(), now: @now)

    %{
      member_scope: member_scope,
      policy: policy,
      policy_version: policy_version,
      requirement: requirement,
      requirement_version: version
    }
  end

  defp basis(query), do: ContactPlanning.planning_basis(@organization_id, @mission_id, query)

  defp pin(version) do
    %{
      contact_requirement_id: version.contact_requirement_id,
      contact_requirement_version: version.version,
      input_content_sha256: version.content_sha256
    }
  end

  test "the active policy is the version in force", c do
    assert {:ok, %PlanningBasis{policy: policy, drift: []}} =
             basis(%PlanningBasis.Query{policy: :active})

    assert policy.fleet_planning_policy_id == c.policy.fleet_planning_policy_id
    assert policy.content_sha256 == c.policy_version.content_sha256
  end

  test "an exact policy version reports whether it is still the active one", c do
    exact =
      {:exact, c.policy.fleet_planning_policy_id, c.policy_version.version}

    assert {:ok, %PlanningBasis{drift: [], active_policy: %{version: version}}} =
             basis(%PlanningBasis.Query{policy: exact, active_policy: true})

    assert version == c.policy_version.version

    assert {:ok, %PlanningBasis{drift: [], active_policy: nil}} =
             basis(%PlanningBasis.Query{policy: exact})

    assert {:error, :fleet_planning_policy_version_not_found} =
             basis(%PlanningBasis.Query{
               policy: {:exact, c.policy.fleet_planning_policy_id, 99},
               active_policy: true
             })
  end

  test "the locked active policy needs a transaction, as the lock it wraps does" do
    assert {:error, :fleet_planning_policy_transaction_required} =
             basis(%PlanningBasis.Query{policy: :active, lock: true})

    assert {:ok, {:ok, %PlanningBasis{policy: %{}}}} =
             Repo.transaction(fn -> basis(%PlanningBasis.Query{policy: :active, lock: true}) end)
  end

  test "requirements by id come back in request order, a missing one is drift", c do
    ids = [c.requirement.contact_requirement_id, "no-such-requirement"]

    assert {:ok, %PlanningBasis{requirements: [{requirement, version}], drift: drift}} =
             basis(%PlanningBasis.Query{requirements: {:ids, ids}})

    assert requirement.contact_requirement_id == c.requirement.contact_requirement_id
    assert version.version == c.requirement_version.version
    assert drift == [{{:requirement, "no-such-requirement"}, :missing}]
  end

  test "pinned requirements that are still current have no drift", c do
    assert {:ok, %PlanningBasis{requirements: [{_, version}], drift: []}} =
             basis(%PlanningBasis.Query{requirements: {:pinned, [pin(c.requirement_version)]}})

    assert version.content_sha256 == c.requirement_version.content_sha256
  end

  test "a pin whose requirement was versioned, closed or rewritten is drift", c do
    id = c.requirement.contact_requirement_id
    pinned = pin(c.requirement_version)

    assert {:ok, %PlanningBasis{requirements: [], drift: [{{:requirement, ^id}, :changed}]}} =
             basis(%PlanningBasis.Query{
               requirements:
                 {:pinned, [%{pinned | input_content_sha256: String.duplicate("0", 64)}]}
             })

    assert {:ok, _requirement, _version} =
             ContactRequirements.version(
               c.member_scope,
               @mission_id,
               id,
               c.requirement_version.version,
               requirement_attrs(%{rationale: "A second look"}),
               now: DateTime.add(@now, 60, :second)
             )

    assert {:ok, %PlanningBasis{requirements: [], drift: [{{:requirement, ^id}, :changed}]}} =
             basis(%PlanningBasis.Query{requirements: {:pinned, [pinned]}})
  end

  test "a window returns the active requirements that overlap it, capped at the limit" do
    from = DateTime.add(@now, 0, :second)
    until = DateTime.add(@now, 86_400, :second)

    assert {:ok, %PlanningBasis{requirements: [{_, _}], drift: []}} =
             basis(%PlanningBasis.Query{requirements: {:window, from, until, 10}})

    far = DateTime.add(@now, 30 * 86_400, :second)

    assert {:ok, %PlanningBasis{requirements: []}} =
             basis(%PlanningBasis.Query{
               requirements: {:window, far, DateTime.add(far, 3_600, :second), 10}
             })
  end

  defp requirement_attrs(overrides \\ %{}) do
    Map.merge(
      %{
        spacecraft_id: @spacecraft_id,
        service_direction: :downlink,
        contact_intent: "payload_downlink",
        earliest_start: DateTime.add(@now, 3_600, :second),
        latest_end: DateTime.add(@now, 10_800, :second),
        success_measure: :minimum_duration,
        minimum_duration_seconds: 600,
        preferred_duration_seconds: 900,
        minimum_data_volume_bytes: nil,
        contact_count: 1,
        minimum_separation_seconds: 0,
        priority: :high,
        provider_constraints_document: %{"allowed" => [], "excluded" => []},
        station_constraints_document: %{"allowed" => [], "excluded" => []},
        policy_constraints_document: %{},
        approval_policy_document: %{"mode" => "manual"},
        rationale: "Protect recorder margin",
        metadata: %{"source" => "fleet-run-test"}
      },
      overrides
    )
  end

  defp policy_attrs do
    %{
      horizon_document: %{
        "max_horizon_seconds" => 86_400,
        "requirement_concurrency" => 4,
        "provider_search_concurrency" => 2,
        "reuse_freshness_seconds" => 300
      },
      scoring_document: %{
        "priority_weight" => 2_000,
        "deadline_weight" => 1_000,
        "scarcity_weight" => 800,
        "local_improvement_limit" => 100,
        "local_improvement_width" => 2
      },
      resource_policy_document: %{
        "default_exclusive_capacity" => 1,
        "capacities" => %{}
      },
      budget_quota_document: %{
        "max_contacts" => 100,
        "max_estimated_cost_micros" => nil,
        "currency" => nil,
        "per_provider" => %{},
        "critical_contact_reserve" => 0,
        "critical_cost_reserve_micros" => 0
      },
      redundancy_document: %{
        "distinct_provider_required" => false,
        "distinct_station_required" => false,
        "distinct_service_pool_required" => false
      },
      automation_repair_document: %{
        "mode" => "advisory",
        "execution_concurrency" => 2,
        "max_repair_attempts" => 2,
        "repair_horizon_seconds" => 43_200,
        "automatic_submission" => false
      }
    }
  end

  defp scope(organization, role) do
    user =
      User.new(%{
        user_id: "basis-user-#{role}",
        email: "basis-#{role}@example.test",
        display_name: "Basis #{role}"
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
end
