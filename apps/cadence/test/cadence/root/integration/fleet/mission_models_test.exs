# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Models.MissionModelsTest do
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Catalog.MissionModel.Layer
  alias Cadence.Fleet.ActivationExecution, as: ControlActivations
  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.Activations, as: ManagementActivations
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.MissionControl
  alias Cadence.Fleet.MissionControl.Reconciler
  alias Cadence.Fleet.ModelPromotion
  alias Cadence.MissionModelApproval
  alias Cadence.MissionModelCatalogNaming
  alias Cadence.MissionModelFixtures
  alias Cadence.MissionRuntime.Engine
  alias Cadence.Models.MissionModels
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope

  @organization_id "org-mission-models"

  setup do
    previous_governance = Application.get_env(:cadence_fleet, :activation_governance, [])
    Application.put_env(:cadence_fleet, :activation_governance, approval_required: true)
    mission_id = "mission-models-#{System.unique_integer([:positive])}"
    persist_mission_scope(@organization_id, mission_id)

    on_exit(fn ->
      Application.put_env(:cadence_fleet, :activation_governance, previous_governance)
      MissionControl.stop(mission_id)
      Engine.stop_mission(mission_id)
    end)

    %{mission_id: mission_id}
  end

  test "an approved revision and exact binding set apply as one runtime generation", %{
    mission_id: mission_id
  } do
    binding_set = persist_binding_set(mission_id)
    revision = compile_and_approve(mission_id)

    requester = user_scope("requester")
    approver = user_scope("approver")

    assert {:ok, request} =
             MissionModelFixtures.request_model_activation(
               requester,
               mission_id,
               revision.revision_id,
               binding_set.binding_set_id,
               binding_set.version,
               at: ~U[2026-08-11 12:00:00Z]
             )

    assert request.state == :approval_pending
    assert request.metadata["mission_model"]["revision_id"] == revision.revision_id
    assert is_binary(request.metadata["mission_model_comparison"]["comparison_report_id"])

    assert {:ok, _request, _decision, approved} =
             ManagementActivations.approve(
               approver,
               request.activation_request_id,
               "qualified mission model"
             )

    assert {:ok, execution} =
             ControlActivations.execute(approved, now: ~U[2026-08-11 12:00:00Z])

    assert {:ok, activation} =
             ActivationGenerations.fetch_active_activation(@organization_id, mission_id)

    assert execution.activation_id == activation.activation_id
    assert activation.generation == 1
    assert activation.binding_set_id == binding_set.binding_set_id
    assert get_in(activation.metadata, ["mission_model", "revision_id"]) == revision.revision_id

    assert {:ok, basis} = ModelPromotion.runtime_basis(activation)
    assert basis.mission_model_revision_id == revision.revision_id
    assert map_size(basis.runtime_plans) == 4

    snapshot = Reconciler.snapshot(mission_id)
    assert snapshot.applied_generation == activation.generation
    assert snapshot.last_error == nil
  end

  defp user_scope(prefix) do
    user_id = "#{prefix}-#{System.unique_integer([:positive])}"

    user =
      User.new(%{
        user_id: user_id,
        email: user_id <> "@example.test",
        display_name: user_id,
        capabilities: [:platform_admin]
      })

    Scope.new(%{user: user, organization_id: @organization_id, admin_mode?: true})
  end

  defp persist_binding_set(mission_id) do
    binding_set =
      BindingSet.new(%{
        organization_id: @organization_id,
        mission_id: mission_id,
        binding_set_id: "mission-model-runtime-binding",
        version: 1
      })

    assert {:ok, persisted} = Governance.persist_binding_set(binding_set)
    persisted
  end

  defp compile_and_approve(mission_id) do
    layer =
      Layer.new(%{
        organization_id: @organization_id,
        mission_id: mission_id,
        name: "empty executable model",
        declarations: [%{kind: :space_system, qualified_name: "/"}]
      })

    assert {:ok, compilation} = MissionModels.compile_layers([layer])

    MissionModelCatalogNaming.name!(
      @organization_id,
      mission_id,
      compilation.revision.revision_id
    )

    # The decision itself is RevisionDecisionsTest's.
    assert {:ok, revision} =
             MissionModelApproval.approve!(
               @organization_id,
               mission_id,
               compilation.revision.revision_id
             )

    revision
  end
end
