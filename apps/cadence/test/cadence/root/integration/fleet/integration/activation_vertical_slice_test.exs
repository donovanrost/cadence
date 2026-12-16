# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Integration.ActivationVerticalSliceTest do
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  @moduletag :config

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Catalog.MissionModel.Layer
  alias Cadence.Fleet.ActivationExecution, as: ControlActivations
  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.ActivationPolicy
  alias Cadence.Fleet.Activations, as: ManagementActivations
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.MissionControl.Reconciler
  alias Cadence.MissionModelApproval
  alias Cadence.MissionModelCatalogNaming
  alias Cadence.MissionModelFixtures
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.MissionGenerations, as: RuntimeMissions
  alias Cadence.Models.MissionModels
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Auth.ServiceIdentity

  setup do
    previous_governance = Application.get_env(:cadence_fleet, :activation_governance, [])
    Application.put_env(:cadence_fleet, :activation_governance, approval_required: true)

    on_exit(fn ->
      Application.put_env(:cadence_fleet, :activation_governance, previous_governance)
    end)

    :ok
  end

  test "approved intent executes once and converges the exact data-plane generation" do
    organization_id = unique("org-vertical-activation")
    mission_id = unique("mission-vertical-activation")
    persist_mission_scope(organization_id, mission_id)

    binding_set =
      BindingSet.new(%{
        organization_id: organization_id,
        mission_id: mission_id,
        binding_set_id: "vertical-basis",
        version: 1
      })

    assert {:ok, ^binding_set} =
             Governance.persist_binding_set(organization_id, binding_set)

    requester = user_scope(organization_id, unique("requester"))
    approver = user_scope(organization_id, unique("approver"))
    revision = persist_approved_model(organization_id, mission_id)

    assert {:ok, request} =
             MissionModelFixtures.request_model_activation(
               requester,
               mission_id,
               revision.revision_id,
               binding_set.binding_set_id,
               1
             )

    assert {:ok, _request, _decision, approved} =
             ManagementActivations.approve(
               approver,
               request.activation_request_id,
               "approved for operations"
             )

    assert {:ok, execution} = ControlActivations.execute(approved)
    assert execution.status == :succeeded
    assert execution.activation_request_id == request.activation_request_id
    assert execution.generation == 1

    assert {:ok, runtime_spec} = RuntimeMissions.applied_spec(mission_id)
    assert runtime_spec.activation_request_id == request.activation_request_id
    assert runtime_spec.generation == execution.generation
    assert runtime_spec.binding_set == binding_set

    assert %{state: :approved} =
             ManagementActivations.latest_request(organization_id, mission_id)

    assert {:ok, %{generation: 1}} =
             ControlActivations.fetch_active_basis(organization_id, mission_id)

    assert {:ok, %{generation: 1}} = RuntimeMissions.applied_summary(mission_id)

    assert {:ok, same_execution} = ControlActivations.execute(approved)
    assert same_execution.activation_execution_id == execution.activation_execution_id
    assert Enum.count(ActivationGenerations.list_activations(organization_id, mission_id)) == 1

    assert :ok = Engine.stop_mission(mission_id)

    assert %{state: :approved} =
             ManagementActivations.latest_request(organization_id, mission_id)

    assert {:ok, %{generation: 1}} =
             ControlActivations.fetch_active_basis(organization_id, mission_id)

    assert {:error, :mission_runtime_not_running} = RuntimeMissions.applied_summary(mission_id)

    assert {:ok, %{generation: 1}} = Reconciler.reconcile(mission_id)

    assert {:ok, %{generation: 1}} = RuntimeMissions.applied_spec(mission_id)
  end

  test "policy-approved intent executes without a human decision when approval is disabled" do
    Application.put_env(:cadence_fleet, :activation_governance, approval_required: false)

    organization_id = unique("org-policy-activation")
    mission_id = unique("mission-policy-activation")
    persist_mission_scope(organization_id, mission_id)

    binding_set = persist_binding_set(organization_id, mission_id, "policy-basis")
    requester = user_scope(organization_id, unique("requester"))
    revision = persist_approved_model(organization_id, mission_id)

    assert {:ok, %{state: :approved} = request} =
             MissionModelFixtures.request_model_activation(
               requester,
               mission_id,
               revision.revision_id,
               binding_set.binding_set_id,
               binding_set.version,
               metadata: %{"source" => "policy-test"}
             )

    assert {:ok, approved} =
             ManagementActivations.fetch_approved(request.activation_request_id)

    assert approved.approval_decision_ids == []
    assert approved.metadata["source"] == "policy-test"
    assert approved.metadata["mission_model"]["revision_id"] == revision.revision_id
    assert {:ok, %{status: :succeeded}} = ControlActivations.execute(approved)

    assert {:ok, activation} =
             ControlActivations.fetch_active_basis(organization_id, mission_id)

    assert activation.activation_request_id == request.activation_request_id
    assert activation.metadata["source"] == "policy-test"
    assert activation.metadata["mission_model"]["revision_id"] == revision.revision_id

    assert :ok = Engine.stop_mission(mission_id)
  end

  test "the requester cannot approve their own activation request" do
    organization_id = unique("org-self-approval")
    mission_id = unique("mission-self-approval")
    persist_mission_scope(organization_id, mission_id)

    binding_set = persist_binding_set(organization_id, mission_id, "self-approval-basis")
    requester = user_scope(organization_id, unique("requester"))

    assert {:ok, request} =
             ManagementActivations.request(
               requester,
               mission_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    assert {:error, :activation_self_approval_forbidden} =
             ManagementActivations.approve(
               requester,
               request.activation_request_id,
               "self approval must fail"
             )
  end

  describe "a service identity's request (#280)" do
    setup do
      organization_id = unique("org-service-request")
      mission_id = unique("mission-service-request")
      %{organization: organization} = persist_mission_scope(organization_id, mission_id)
      issuer = user_scope(organization_id, unique("issuer"))

      {:ok, %{service_identity: service}} =
        Auth.issue_service_identity(
          ServiceIdentity.new(%{
            organization_id: organization_id,
            mission_id: mission_id,
            display_name: "Rollout bot",
            capabilities: [:mission_admin]
          }),
          issuer
        )

      service_scope =
        Scope.new(%{
          organization_id: organization_id,
          organization: organization,
          service_identity: service
        })

      binding_set = persist_binding_set(organization_id, mission_id, "service-request-basis")

      %{
        organization_id: organization_id,
        mission_id: mission_id,
        issuer: issuer,
        service: service,
        service_scope: service_scope,
        binding_set: binding_set,
        request: request!(service_scope, mission_id, binding_set)
      }
    end

    test "its issuer can't approve it, and the refusal names the service", c do
      id = c.service.service_identity_id

      assert {:error,
              {:activation_self_approval_forbidden,
               %{via_service: %{id: ^id, name: "Rollout bot"}}}} =
               ManagementActivations.approve(c.issuer, c.request.activation_request_id, "mine")

      refute match?(
               {:error, {:activation_self_approval_forbidden, _}},
               ManagementActivations.approve(
                 user_scope(c.organization_id, unique("other")),
                 c.request.activation_request_id,
                 "someone else"
               )
             )
    end

    test "under 'direct' a request still needs no approval: #280 adds no refusal", c do
      put_approval_requirement(c.issuer, c.mission_id, "direct")
      assert %{state: :approved} = request!(c.service_scope, c.mission_id, c.binding_set)
    end

    test "with nobody on record for the service, nobody can approve it", c do
      Cadence.ServiceIdentityFixtures.forget_accountables!(c.service.service_identity_id)

      id = c.service.service_identity_id

      assert {:error, {:activation_approver_authors_unknown, %{service: %{id: ^id}}}} =
               ManagementActivations.approve(
                 user_scope(c.organization_id, unique("other")),
                 c.request.activation_request_id,
                 "unknown authors"
               )
    end
  end

  defp request!(service_scope, mission_id, binding_set) do
    assert {:ok, request} =
             ManagementActivations.request(
               service_scope,
               mission_id,
               binding_set.binding_set_id,
               binding_set.version
             )

    request
  end

  defp put_approval_requirement(scope, mission_id, requirement) do
    policy = ActivationPolicy.load(scope.organization_id, mission_id)

    {:ok, _} =
      ActivationPolicy.save(scope, mission_id, policy.token, %{
        "value" => %{"approval_requirement" => requirement}
      })
  end

  defp persist_binding_set(organization_id, mission_id, binding_set_id) do
    binding_set =
      BindingSet.new(%{
        organization_id: organization_id,
        mission_id: mission_id,
        binding_set_id: binding_set_id,
        version: 1
      })

    assert {:ok, ^binding_set} =
             Governance.persist_binding_set(organization_id, binding_set)

    binding_set
  end

  defp persist_approved_model(organization_id, mission_id) do
    layer =
      Layer.new(%{
        organization_id: organization_id,
        mission_id: mission_id,
        name: "Activation vertical slice",
        declarations: [%{kind: :space_system, qualified_name: "/"}]
      })

    assert {:ok, compilation} = MissionModels.compile_layers([layer])
    MissionModelCatalogNaming.name!(organization_id, mission_id, compilation.revision.revision_id)

    assert {:ok, revision} =
             MissionModelApproval.approve!(
               organization_id,
               mission_id,
               compilation.revision.revision_id
             )

    revision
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

  defp unique(prefix), do: "#{prefix}-#{System.unique_integer([:positive])}"
end
