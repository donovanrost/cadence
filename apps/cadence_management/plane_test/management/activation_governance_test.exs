defmodule Cadence.Management.ActivationGovernanceTest do
  use ExUnit.Case, async: false

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Management.Activations
  alias Cadence.Management.Governance
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Auth.ServiceIdentity
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Organizations.Contracts.Organization
  alias Cadence.TestSupport.NotRunning
  alias Ecto.Adapters.SQL.Sandbox

  setup do
    {:ok, _started_apps} = Application.ensure_all_started(:ecto_sql)
    # Platform is its own application (AP): started here, stopped with the test.
    {:ok, _started} = Application.ensure_all_started(:cadence_platform)
    on_exit(fn -> Application.stop(:cadence_platform) end)
    Sandbox.mode(Cadence.Platform.Repo, :manual)
    owner = Sandbox.start_owner!(Cadence.Platform.Repo, shared: false)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    :ok
  end

  test "persists a distinct human approval without booting Control or Data" do
    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.MissionRuntime.Engine.Supervisor"
    ])

    organization_id = unique("org-activation")
    mission_id = unique("mission-activation")
    persist_basis(organization_id, mission_id)

    requester = user_scope(organization_id, unique("requester"))
    approver = user_scope(organization_id, unique("approver"))

    assert {:ok, request} =
             Activations.request(requester, mission_id, "governed-basis", 1,
               change_class: :mission_data_plane,
               now: ~U[2026-07-21 12:00:00Z]
             )

    assert request.state == :approval_pending
    assert request.requester_actor_id == requester.user.user_id
    assert request.policy_document["required_human_approvals"] == 1

    assert {:error, :activation_self_approval_forbidden} =
             Activations.approve(
               requester,
               request.activation_request_id,
               "self approval must fail"
             )

    assert {:error, :human_activation_approver_required} =
             Activations.approve(
               service_scope(organization_id, mission_id, unique("service")),
               request.activation_request_id,
               "service approval must fail"
             )

    assert {:ok, approved_request, decision, approved} =
             Activations.approve(
               approver,
               request.activation_request_id,
               "independent flight approval",
               now: ~U[2026-07-21 12:01:00Z]
             )

    assert approved_request.state == :approved
    assert decision.actor_id == approver.user.user_id
    assert approved.activation_request_id == request.activation_request_id
    assert approved.approval_decision_ids == [decision.activation_decision_id]
    assert {:ok, ^approved} = Activations.fetch_approved(request.activation_request_id)

    NotRunning.assert_not_running([
      "Cadence.Control.Supervisor",
      "Cadence.MissionRuntime.Engine.Supervisor"
    ])
  end

  defp persist_basis(organization_id, mission_id) do
    organization =
      Organization.new(%{
        organization_id: organization_id,
        slug: organization_id,
        display_name: organization_id
      })

    mission =
      Mission.new(%{
        mission_id: mission_id,
        organization_id: organization_id,
        slug: mission_id,
        display_name: mission_id
      })

    assert {:ok, _organization} = Organizations.persist_organization(organization)
    assert {:ok, _mission} = Missions.persist_mission(mission)

    binding_set =
      BindingSet.new(%{
        organization_id: organization_id,
        mission_id: mission_id,
        binding_set_id: "governed-basis",
        version: 1
      })

    assert {:ok, ^binding_set} =
             Governance.persist_binding_set(organization_id, binding_set)
  end

  defp user_scope(organization_id, user_id) do
    user =
      User.new(%{
        user_id: user_id,
        email: user_id <> "@example.test",
        display_name: user_id,
        capabilities: [:platform_admin]
      })

    Scope.new(%{user: user, organization_id: organization_id, admin_mode?: true})
  end

  defp service_scope(organization_id, mission_id, service_identity_id) do
    identity =
      ServiceIdentity.new(%{
        service_identity_id: service_identity_id,
        organization_id: organization_id,
        mission_id: mission_id,
        display_name: service_identity_id,
        capabilities: [:mission_admin]
      })

    %Scope{
      actor_kind: :service,
      organization_id: organization_id,
      mission_id: mission_id,
      service_identity: identity,
      capabilities: MapSet.new(identity.capabilities)
    }
  end

  defp unique(prefix), do: "#{prefix}-#{System.unique_integer([:positive])}"
end
