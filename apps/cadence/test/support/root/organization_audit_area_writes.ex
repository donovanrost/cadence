# planes:home root
# One audited write per area source, through the owning area's public function: an integration helper (DEC-ORCH-29).
defmodule Cadence.Integration.OrganizationAuditAreaWrites do
  @moduledoc """
  R108d: the write that makes one record of each audit source the areas own (Fleet, Commanding,
  Telemetry, Contacts, ContactPlanning, DataConnections, Workspace dashboards). Every function
  calls the area's public write, never a row insert, so the publisher beside the write is what
  the coverage test sees. Each returns `{organization_id, mission_id}` of the world it wrote in.
  """

  import Cadence.CommandGroupFixtures
  import Cadence.ConfigurationFixtures

  alias Cadence.Commanding.CommandGroups.GroupSubmission
  alias Cadence.ContactPlanning.PlanningPolicies.FleetPlanningPolicies
  alias Cadence.ContactPlanning.Plans.ContactPlanApprovals
  alias Cadence.ContactPlanning.Plans.Store.{ContactPlanRow, ContactPlanVersionRow}
  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Schedule.Contracts.ContactAction
  alias Cadence.DataConnections.DataSources
  alias Cadence.Fleet.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Fleet.Configuration
  alias Cadence.Fleet.ModelRevisionDecisions
  alias Cadence.Flight.DataSources.DataSource
  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.AlarmActions
  alias Cadence.Telemetry.Alarms.EpisodeRow
  alias Cadence.Workspace.DashboardDefinitions.ConfigAudit
  alias Cadence.Workspace.DashboardDefinitions.Contracts.Document
  alias Cadence.Workspace.DashboardDefinitions.Documents

  @type world :: {binary(), binary()}

  @spec revision() :: world()
  def revision do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-rev")
    admin = member_scope(org, :organization_admin, "Rev Admin")
    restore = Cadence.ActivationGovernanceFixtures.with_approval_required(false)

    try do
      {:ok, staged} =
        Configuration.stage(
          admin,
          mission,
          %{summary: "Audit"},
          [
            %{
              kind: "spacecraft_profile",
              action: :create,
              entity_id: "profile-audit",
              document: profile_doc("Audit")
            }
          ]
        )

      {:ok, %{state: :applied}} =
        Configuration.submit(admin, mission, staged.change_set_id, %{
          reason: "Audit write",
          expected_version: staged.version
        })
    after
      restore.()
    end

    {org, mission}
  end

  @spec model() :: world()
  def model do
    org = unique("org-audit-model")
    mission = unique("mission-audit-model")
    %{organization: organization} = Cadence.DataCase.persist_mission_scope(org, mission)
    admin = scope(organization, "audit-model-admin", :organization_admin)

    revision =
      Fixtures.persist_imported_revision!(org, mission, approve: false).mission_model_revision_id

    {:ok, %{status: :rejected}} =
      ModelRevisionDecisions.reject(admin, mission, revision, "Not this one")

    {org, mission}
  end

  @spec commanding() :: world()
  def commanding do
    c = setup!(2)

    draft =
      draft(c.spacecraft, [command(c, "SET_COUNTER", %{"amount" => 2})], %{
        log_entry: "Reset counters"
      })

    {:ok, _group} =
      GroupSubmission.submit(c.scope, c.mission, draft, preflight_digest: digest(c, draft))

    {c.org, c.mission}
  end

  @spec alarm() :: world()
  def alarm do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-alarm")
    operator = member_scope(org, :organization_admin, "Alarm Operator")
    now = DateTime.utc_now()

    Repo.insert_all(EpisodeRow, [
      %{
        episode_id: "episode-audit",
        organization_id: org,
        mission_id: mission,
        spacecraft_id: "sc-audit",
        spacecraft_scope_id: "sc-audit",
        source: "ground_limit",
        subject_key: "subject-audit",
        parameter_ref: "param-audit",
        point_name: "Battery temperature",
        source_state: "warning",
        last_observed_at: now,
        last_evaluated_at: now,
        context: %{},
        severity: "caution",
        peak_severity: "caution",
        state: "active",
        opened_at: now,
        inserted_at: now,
        updated_at: now
      }
    ])

    {:ok, _episode} = AlarmActions.acknowledge(operator, mission, "episode-audit", nil)
    {org, mission}
  end

  @spec contact() :: world()
  def contact do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-contact")

    {:ok, _action} =
      ContactStore.persist_action(
        ContactAction.new(%{
          organization_id: org,
          mission_id: mission,
          scheduled_contact_id: "scheduled-audit",
          action_kind: :scheduled_contact_canceled,
          reason: "Antenna fault",
          actor: %{"kind" => "user", "id" => "audit-user"}
        })
      )

    {org, mission}
  end

  @spec plan() :: world()
  def plan do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-plan")
    admin = member_scope(org, :organization_admin, "Plan Admin")
    hash = String.duplicate("a", 64)
    wrap = &JsonDocument.wrap_value/1

    Repo.insert!(%ContactPlanRow{
      contact_plan_id: "plan-audit",
      organization_id: org,
      mission_id: mission,
      current_version: 1,
      lifecycle_state: "pending_approval",
      created_by: "audit-author",
      lifecycle_changed_by: "audit-author",
      lifecycle_changed_at: DateTime.utc_now(),
      lifecycle_reason: ""
    })

    Repo.insert!(%ContactPlanVersionRow{
      contact_plan_version_id: "plan-audit-v1",
      contact_plan_id: "plan-audit",
      organization_id: org,
      mission_id: mission,
      version: 1,
      requirement_refs_document: wrap.(%{}),
      planning_run_refs_document: wrap.(%{}),
      coverage_document: wrap.(%{}),
      conflict_document: wrap.(%{}),
      unsatisfied_document: wrap.(%{}),
      policy_snapshot_document: wrap.(%{}),
      rationale: "",
      content_sha256: hash,
      created_by: "audit-author",
      created_at: DateTime.utc_now()
    })

    {:ok, _plan, _version, _approval} =
      ContactPlanApprovals.reject(admin, mission, "plan-audit", 1, hash, "Gaps over the pole")

    {org, mission}
  end

  @spec policy() :: world()
  def policy do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-policy")
    admin = member_scope(org, :organization_admin, "Policy Admin")

    {:ok, _policy, _version} =
      FleetPlanningPolicies.create(admin, mission, %{reason: "First policy"})

    {org, mission}
  end

  @spec data_source() :: world()
  def data_source do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-data")

    {:ok, _source} =
      DataSources.persist_data_source(
        %DataSource{
          data_source_id: unique("ds-audit"),
          owner: :customer,
          kind: :managed_tsdb,
          adapter: :telemetry,
          organization_id: org,
          mission_id: mission,
          isolation_level: :mission_isolated,
          capabilities: %{range_scan?: true},
          metadata: %{}
        },
        actor_id: "audit-user"
      )

    {org, mission}
  end

  @spec dashboard() :: world()
  def dashboard do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-dash")

    dashboard_id = unique("dash-audit")

    {:ok, _} =
      Documents.persist(org, %Document{
        dashboard_id: dashboard_id,
        organization_id: org,
        mission_id: mission,
        name: "Ops wall",
        description: nil,
        metadata: %{},
        placements: []
      })

    :ok = Documents.archive(org, mission, dashboard_id, actor_id: "audit-user")
    {org, mission}
  end

  @spec dashboard_config() :: world()
  def dashboard_config do
    %{organization_id: org, mission_id: mission} = configuration_mission("audit-dashcfg")
    scope = member_scope(org, :organization_admin, "Dash Admin")

    :ok =
      ConfigAudit.record(scope, mission, :playlist_created, %{
        kind: "playlist",
        id: "playlist-audit",
        label: "Ops wall"
      })

    {org, mission}
  end

  defp scope(organization, user_id, role) do
    user = User.new(%{user_id: user_id, email: "#{user_id}@example.test", display_name: user_id})

    Scope.new(%{
      user: user,
      organization_id: organization.organization_id,
      organization: organization,
      organization_membership:
        OrganizationMembership.new(%{
          user_id: user_id,
          organization_id: organization.organization_id,
          role: role
        })
    })
  end
end
