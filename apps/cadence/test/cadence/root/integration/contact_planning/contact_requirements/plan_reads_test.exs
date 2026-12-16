# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.ContactPlanning.ContactRequirements.PlanReadsTest do
  @moduledoc """
  The approval-time requirement lock (Z1-S5a moved it out of `ContactPlanApprovals`, statement
  verbatim): two approvals of plans that rest on one requirement serialize on its row. This runs on
  real connections (no sandbox transaction), because inside one sandboxed connection a row lock can
  never block anyone.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.ContactPlanning.ContactRequirements.ContactRequirements
  alias Cadence.ContactPlanning.ContactRequirements.PlanReads
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope

  @now ~U[2026-07-16 20:00:00.000000Z]

  setup do
    suffix = System.unique_integer([:positive])
    org_id = "org-plan-reads-#{suffix}"
    mission_id = "mission-plan-reads-#{suffix}"
    spacecraft_id = "spacecraft-plan-reads-#{suffix}"

    %{organization: organization, mission: mission} = persist_mission_scope(org_id, mission_id)

    assert {:ok, _spacecraft} =
             SpacecraftStore.persist_spacecraft(
               org_id,
               Spacecraft.new(%{
                 spacecraft_id: spacecraft_id,
                 mission_id: mission.mission_id,
                 display_name: "Asteria"
               })
             )

    scope = member_scope(organization)

    assert {:ok, requirement, version} =
             ContactRequirements.create(scope, mission_id, requirement_attrs(spacecraft_id),
               now: @now
             )

    %{
      plan_version: %{organization_id: org_id, mission_id: mission_id},
      requirement_id: requirement.contact_requirement_id,
      version: version.version
    }
  end

  test "lock_current returns the active requirement's current version", c do
    assert {:ok, {:ok, current}} =
             Repo.transaction(fn ->
               PlanReads.lock_current(c.plan_version, c.requirement_id, c.version)
             end)

    assert current.contact_requirement_id == c.requirement_id
    assert current.version == c.version
  end

  test "a changed requirement is refused with the same errors as before", c do
    assert {:ok, {:error, :contact_plan_requirement_changed}} =
             Repo.transaction(fn ->
               PlanReads.lock_current(c.plan_version, c.requirement_id, c.version + 1)
             end)

    assert {:ok, {:error, :contact_plan_requirement_not_found}} =
             Repo.transaction(fn ->
               PlanReads.lock_current(c.plan_version, "no-such-requirement", 1)
             end)
  end

  test "two approvals lock the same requirement one after the other", c do
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          assert {:ok, _} = PlanReads.lock_current(c.plan_version, c.requirement_id, c.version)
          send(parent, :holding)

          receive do
            :release -> :released
          after
            10_000 -> :timed_out
          end
        end)
      end)

    assert_receive :holding, 5_000

    waiter =
      Task.async(fn ->
        Repo.transaction(fn ->
          PlanReads.lock_current(c.plan_version, c.requirement_id, c.version)
        end)
      end)

    # The second approval cannot take the row while the first holds it.
    assert Task.yield(waiter, 500) == nil

    send(holder.pid, :release)
    assert {:ok, :released} = Task.await(holder, 5_000)
    assert {:ok, {:ok, _current}} = Task.await(waiter, 5_000)
  end

  defp member_scope(organization) do
    user =
      User.new(%{
        user_id: "plan-reads-user",
        email: "plan-reads@example.test",
        display_name: "Plan reads"
      })

    membership =
      OrganizationMembership.new(%{
        user_id: user.user_id,
        organization_id: organization.organization_id,
        role: :member
      })

    Scope.new(%{
      user: user,
      organization_id: organization.organization_id,
      organization: organization,
      organization_membership: membership
    })
  end

  defp requirement_attrs(spacecraft_id) do
    %{
      spacecraft_id: spacecraft_id,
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
      policy_constraints_document: %{
        "maximum_later_start_shift_seconds" => 60,
        "approved_station_substitutions" => []
      },
      approval_policy_document: %{"mode" => "manual"},
      rationale: "Downlink recorder",
      metadata: %{}
    }
  end
end
