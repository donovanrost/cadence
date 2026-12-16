# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Integration.ActivationPreflightTest do
  @moduledoc """
  An approval is recorded only for a request whose apply could run (director 11-17): every approve
  path runs the deterministic checks an apply runs (`Control.Activations.deterministic_check_list/0`)
  BEFORE deciding. A refused request records no decision and stays pending, and the refusal is the
  code execute would have hit after recording 'approved'.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Catalog.MissionModel.Layer
  alias Cadence.Fleet.ActivationExecution, as: ControlActivations
  alias Cadence.Fleet.ActivationRequests
  alias Cadence.Fleet.Activations, as: ManagementActivations
  alias Cadence.Fleet.Activations.{ActivationDecisionRow, ActivationRequestRow}
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.MissionControl
  alias Cadence.MissionModelApproval
  alias Cadence.MissionModelCatalogNaming
  alias Cadence.MissionModelFixtures
  alias Cadence.MissionRuntime.Engine
  alias Cadence.Models.MissionModels
  alias Cadence.Models.MissionModels.RevisionRow
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.JsonDocument

  @organization_id "org-activation-preflight"

  setup do
    previous = Application.get_env(:cadence_fleet, :activation_governance, [])
    Application.put_env(:cadence_fleet, :activation_governance, approval_required: true)
    mission_id = "mission-preflight-#{System.unique_integer([:positive])}"
    persist_mission_scope(@organization_id, mission_id)

    on_exit(fn ->
      Application.put_env(:cadence_fleet, :activation_governance, previous)
      MissionControl.stop(mission_id)
      Engine.stop_mission(mission_id)
    end)

    binding_set = persist_binding_set(mission_id)
    revision = compile_and_approve(mission_id)

    {:ok, request} =
      MissionModelFixtures.request_model_activation(
        user_scope("requester"),
        mission_id,
        revision.revision_id,
        binding_set.binding_set_id,
        binding_set.version
      )

    assert request.state == :approval_pending

    %{
      mission_id: mission_id,
      request: request,
      revision: revision,
      approver: user_scope("approver")
    }
  end

  test "a request whose approved content changed isn't approved; nothing is recorded", c do
    set_request(c.request, binding_set_content_sha256: "not-the-binding-set")

    assert {:error, :approved_activation_content_mismatch} = approve(c)
    assert_undecided(c)
  end

  test "a request whose model was un-approved since isn't approved", c do
    {1, _} =
      RevisionRow
      |> where([row], row.revision_id == ^c.revision.revision_id)
      |> Repo.update_all(set: [status: "candidate"])

    assert {:error, :mission_model_revision_not_approved} = approve(c)
    assert_undecided(c)
  end

  test "a request made under another policy isn't approved", c do
    set_request(c.request, policy_document: JsonDocument.wrap_value(%{"policy" => "an-old-one"}))

    assert {:error, :activation_policy_changed} = approve(c)
    assert_undecided(c)
  end

  test "an applicable request is approved as before", c do
    assert {:ok, _request, _decision, _approved} = approve(c)
    assert [_one] = decisions(c)
  end

  test "approve runs the SAME check list as execute: a new check refuses on every approve path",
       c do
    probe = fn _activation, _binding_set -> {:error, :drift_probe} end
    checks = ControlActivations.deterministic_check_list() ++ [probe]

    assert {:error, :drift_probe} =
             ControlActivations.approve(c.approver, c.request.activation_request_id, "ok",
               checks: checks
             )

    assert {:error, :drift_probe} =
             ActivationRequests.approve(
               c.approver,
               c.mission_id,
               c.request.activation_request_id,
               %{"reason" => "ok"},
               checks: checks
             )

    assert_undecided(c)
  end

  test "the approval holds the request's model revision until it records (an un-approval waits)",
       c do
    handler = "preflight-share-lock-#{System.unique_integer([:positive])}"
    config = %{pid: self()}
    :ok = :telemetry.attach(handler, [:cadence, :repo, :query], &__MODULE__.capture/4, config)

    try do
      assert {:ok, _request, _decision, _approved} = approve(c)
    after
      :telemetry.detach(handler)
    end

    queries = drain([])
    revision_id = c.revision.revision_id

    share =
      Enum.find_index(queries, fn {query, params} ->
        query =~ "mission_model_revisions" and query =~ "FOR SHARE" and
          Enum.any?(params, &(&1 == [revision_id] or &1 == revision_id))
      end)

    decision =
      Enum.find_index(queries, fn {query, _params} ->
        query =~ ~r/INSERT INTO "management"."activation_decisions"/
      end)

    assert is_integer(share), "no FOR SHARE on the request's model revision"
    assert is_integer(decision)
    # Held from before the preflight to the end of the decision's transaction: a revision
    # decision (FOR UPDATE on that row) waits until the approval commits.
    assert share < decision
  end

  test "a held apply resumes only once its model is approved again, on the same decision (P4)",
       c do
    assert {:ok, _request, _decision, approved} = approve(c)

    # Approved, then the model's approval goes away before the apply (the window the preflight
    # closes at approve; an older request can still be held here).
    set_revision_status(c, "candidate")

    assert {:error, :mission_model_revision_not_approved} = ControlActivations.execute(approved)

    assert {:ok, %{status: :failed}} =
             ControlActivations.fetch_execution(c.request.activation_request_id)

    # Retry apply re-runs the model gate: refused while the model is unapproved.
    assert {:error, :mission_model_revision_not_approved} =
             ControlActivations.resume(c.approver, c.mission_id, c.request.activation_request_id)

    assert {:ok, %{status: :failed}} =
             ControlActivations.fetch_execution(c.request.activation_request_id)

    # Approved again: the resume applies, on the SAME activation decision (no new one).
    set_revision_status(c, "approved")

    assert {:ok, %{status: :succeeded}} =
             ControlActivations.resume(c.approver, c.mission_id, c.request.activation_request_id)

    assert [_one] = decisions(c)
  end

  defp set_revision_status(c, status) do
    {1, _} =
      RevisionRow
      |> where([row], row.revision_id == ^c.revision.revision_id)
      |> Repo.update_all(set: [status: status])
  end

  @doc false
  def capture(_event, _measurements, %{query: query, params: params}, %{pid: pid}) do
    if self() == pid, do: send(pid, {:query, query, params})
  end

  def capture(_event, _measurements, _metadata, _config), do: :ok

  defp drain(acc) do
    receive do
      {:query, query, params} -> drain([{query, params} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp approve(c),
    do: ControlActivations.approve(c.approver, c.request.activation_request_id, "Reviewed")

  defp assert_undecided(c) do
    assert decisions(c) == []

    assert {:ok, %{state: :approval_pending}} =
             ManagementActivations.fetch(c.approver, c.request.activation_request_id)
  end

  defp decisions(c) do
    ActivationDecisionRow
    |> where([row], row.activation_request_id == ^c.request.activation_request_id)
    |> Repo.all()
  end

  defp set_request(request, fields) do
    {1, _} =
      ActivationRequestRow
      |> where([row], row.activation_request_id == ^request.activation_request_id)
      |> Repo.update_all(set: fields)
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
    {:ok, persisted} =
      Governance.persist_binding_set(
        BindingSet.new(%{
          organization_id: @organization_id,
          mission_id: mission_id,
          binding_set_id: "preflight-binding",
          version: 1
        })
      )

    persisted
  end

  defp compile_and_approve(mission_id) do
    layer =
      Layer.new(%{
        organization_id: @organization_id,
        mission_id: mission_id,
        name: "preflight model",
        declarations: [%{kind: :space_system, qualified_name: "/"}]
      })

    {:ok, compilation} = MissionModels.compile_layers([layer])

    MissionModelCatalogNaming.name!(
      @organization_id,
      mission_id,
      compilation.revision.revision_id
    )

    {:ok, revision} =
      MissionModelApproval.approve!(
        @organization_id,
        mission_id,
        compilation.revision.revision_id
      )

    revision
  end
end
