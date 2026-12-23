defmodule Cadence.Fleet.ModelPromotion do
  @moduledoc """
  Explicit promotion boundary for an atomic Mission Model and binding-set
  runtime generation.

  The durable activation metadata contains the exact revision and plan
  identities. Reconciliation resolves those immutable artifacts and refuses
  drift before handing a complete specification to the data plane.
  """

  alias Cadence.Fleet.ModelPromotion.{ApprovalGate, SpacecraftBindings, Withdrawal, WithdrawnPins}

  alias Cadence.Fleet.Snapshot

  alias Cadence.Catalog.MissionModel.{Revision, RuntimePlan}
  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Models.MissionModels
  alias Cadence.Platform.Auth.Contracts.Scope

  @targets [:telemetry, :algorithm, :monitoring, :command]

  @doc false
  def validate_activation_metadata(organization_id, mission_id, binding_set, metadata) do
    if Snapshot.fleet?(metadata),
      do: validate_fleet(organization_id, mission_id, binding_set, metadata),
      else: validate_model_metadata(organization_id, mission_id, binding_set, metadata)
  end

  # The fleet branch checked each spacecraft's catalog and model but never approval or
  # qualification (#92 a, director 11-15); a revision it introduces now needs both.
  defp validate_fleet(organization_id, mission_id, binding_set, metadata) do
    with :ok <- SpacecraftBindings.validate(organization_id, mission_id, metadata),
         {:ok, entries} <- Snapshot.entries(metadata) do
      ApprovalGate.check(
        organization_id,
        mission_id,
        entries,
        ApprovalGate.running_entries(organization_id, mission_id),
        binding_set
      )
    end
  end

  # Fixture-only until #1147: production activations are always fleets (only the per-spacecraft
  # review creates one); a mission-wide activation exists in test fixtures alone. #1147 refuses
  # it here and deletes this branch with the fixtures.
  defp validate_model_metadata(organization_id, mission_id, binding_set, metadata) do
    case value(metadata, :mission_model) do
      nil ->
        {:error, :mission_model_activation_manifest_required}

      manifest when is_map(manifest) ->
        comparison_ref = value(metadata, :mission_model_comparison, %{})

        with comparison_id when is_binary(comparison_id) and comparison_id != "" <-
               value(comparison_ref, :comparison_report_id),
             {:ok, comparison} <-
               MissionModels.fetch_comparison(organization_id, mission_id, comparison_id),
             :ok <- exact_value(comparison["status"], "passed", :comparison_status),
             :ok <-
               exact_value(
                 comparison["report_sha256"],
                 value(comparison_ref, :report_sha256),
                 :comparison_content
               ),
             :ok <-
               exact_value(
                 comparison["candidate_revision_id"],
                 value(manifest, :revision_id),
                 :comparison_revision
               ),
             :ok <-
               exact_value(
                 comparison["binding_set_id"],
                 binding_set.binding_set_id,
                 :comparison_binding_set
               ),
             :ok <-
               exact_value(
                 comparison["binding_set_version"],
                 binding_set.version,
                 :comparison_binding_set_version
               ),
             {:ok, %Revision{status: :approved} = revision} <-
               MissionModels.fetch_revision(
                 organization_id,
                 mission_id,
                 value(manifest, :revision_id)
               ),
             {:ok, _composition} <-
               MissionModels.require_composition(
                 organization_id,
                 mission_id,
                 revision.revision_id
               ),
             {:ok, plans} <-
               MissionModels.fetch_runtime_plans(
                 organization_id,
                 mission_id,
                 revision.revision_id
               ),
             :ok <- exact_plan_manifest(plans, value(manifest, :plans, %{})),
             :ok <- require_ready_plans(plans) do
          :ok
        else
          {:ok, %Revision{}} -> {:error, :mission_model_revision_not_approved}
          nil -> {:error, :mission_model_comparison_report_required}
          false -> {:error, :mission_model_comparison_report_required}
          {:error, reason} -> {:error, reason}
        end

      _other ->
        {:error, :invalid_mission_model_activation_manifest}
    end
  end

  @doc false
  @spec runtime_basis(BindingSetActivation.t()) ::
          {:ok,
           %{
             optional(:mission_model_revision_id) => binary(),
             optional(:mission_model_content_sha256) => binary(),
             optional(:runtime_plans) => %{atom() => RuntimePlan.t()}
           }}
          | {:error, term()}
  def runtime_basis(%BindingSetActivation{} = activation) do
    if Snapshot.fleet?(activation.metadata),
      do: SpacecraftBindings.runtime_basis(activation),
      else: model_runtime_basis(activation)
  end

  # Fixture-only until #1147: production activations are always fleets (only the per-spacecraft
  # review creates one); a mission-wide activation exists in test fixtures alone. #1147 refuses
  # it here and deletes this branch with the fixtures.
  defp model_runtime_basis(%BindingSetActivation{} = activation) do
    case value(activation.metadata, :mission_model) do
      nil ->
        {:error, :mission_model_activation_manifest_required}

      manifest when is_map(manifest) ->
        runtime_basis(activation.organization_id, activation.mission_id, manifest)

      _other ->
        {:error, :invalid_mission_model_activation_manifest}
    end
  end

  @doc false
  def runtime_basis(organization_id, mission_id, manifest) when is_map(manifest) do
    revision_id = value(manifest, :revision_id)
    expected_revision_hash = value(manifest, :content_sha256)
    expected_plans = value(manifest, :plans, %{})

    with true <- is_binary(revision_id) and revision_id != "",
         true <- is_binary(expected_revision_hash) and expected_revision_hash != "",
         true <- is_map(expected_plans),
         {:ok, %Revision{} = revision} <-
           MissionModels.fetch_revision(
             organization_id,
             mission_id,
             revision_id
           ),
         :ok <- exact_value(revision.content_sha256, expected_revision_hash, :revision_content),
         {:ok, plans} <-
           MissionModels.fetch_runtime_plans(
             organization_id,
             mission_id,
             revision_id
           ),
         :ok <- exact_plan_manifest(plans, expected_plans),
         :ok <- require_ready_plans(plans) do
      {:ok,
       %{
         mission_model_revision_id: revision.revision_id,
         mission_model_content_sha256: revision.content_sha256,
         runtime_plans: plans
       }}
    else
      false -> {:error, :invalid_mission_model_activation_manifest}
      {:error, reason} -> {:error, reason}
    end
  end

  def runtime_basis(_, _, _), do: {:error, :invalid_mission_model_activation_manifest}

  @doc false
  def command_authoring_basis(%BindingSetActivation{} = activation) do
    if Snapshot.fleet?(activation.metadata),
      do: SpacecraftBindings.command_basis(activation, nil),
      else: model_command_authoring_basis(activation)
  end

  # Fixture-only until #1147: production activations are always fleets (only the per-spacecraft
  # review creates one); a mission-wide activation exists in test fixtures alone. #1147 refuses
  # it here and deletes this branch with the fixtures.
  defp model_command_authoring_basis(%BindingSetActivation{} = activation) do
    MissionModels.command_authoring_basis(
      activation.organization_id,
      activation.mission_id,
      value(activation.metadata, :mission_model)
    )
  end

  @doc false
  defp exact_plan_manifest(plans, expected) do
    if Enum.all?(@targets, &exact_plan?(&1, plans, expected)) do
      :ok
    else
      {:error, :mission_model_runtime_plan_manifest_mismatch}
    end
  end

  defp exact_plan?(target, plans, expected) do
    plan = Map.get(plans, target)
    recorded = Map.get(expected, Atom.to_string(target), Map.get(expected, target))

    match?(%RuntimePlan{}, plan) and is_map(recorded) and
      value(recorded, :plan_id) == plan.plan_id and
      value(recorded, :content_sha256) == plan.content_sha256 and
      value(recorded, :target_contract_version) == plan.target_contract_version
  end

  defp require_ready_plans(plans) when map_size(plans) == 4 do
    if Enum.all?(@targets, &match?(%RuntimePlan{status: :ready}, Map.get(plans, &1))) do
      :ok
    else
      {:error, :mission_model_runtime_plans_not_ready}
    end
  end

  defp require_ready_plans(_plans), do: {:error, :mission_model_runtime_plans_not_ready}

  defp exact_value(value, value, _field), do: :ok

  defp exact_value(_value, _expected, field),
    do: {:error, {:mission_model_manifest_mismatch, field}}

  defp value(map, key, default \\ nil),
    do: Map.get(map, key, Map.get(map, Atom.to_string(key), default))

  @doc """
  The runtime basis of one source endpoint of a fleet activation (`SpacecraftBindings.runtime_basis/2`):
  its own entry's model, never the fleet's first.
  """
  @spec source_runtime_basis(BindingSetActivation.t(), binary()) ::
          {:ok, map()} | {:error, term()}
  def source_runtime_basis(%BindingSetActivation{} = activation, source_endpoint_id),
    do: SpacecraftBindings.runtime_basis(activation, source_endpoint_id)

  @doc """
  The runtime basis commands run against for many source endpoints of a fleet activation at once
  (`SpacecraftBindings.command_runtime_bases/2`): `%{source_id => {:ok, basis} | {:error, reason}}`.
  """
  @spec command_runtime_bases(BindingSetActivation.t(), [binary() | nil]) :: %{
          (binary() | nil) => {:ok, map()} | {:error, term()}
        }
  def command_runtime_bases(%BindingSetActivation{} = activation, source_ids),
    do: SpacecraftBindings.command_runtime_bases(activation, source_ids)

  @doc """
  The command authoring basis of many source endpoints at once, `%{source_id => {:ok, basis} |
  {:error, reason}}` (`SpacecraftBindings.command_bases/2`).
  """
  @spec command_bases(BindingSetActivation.t(), [binary()]) :: %{
          binary() => {:ok, map()} | {:error, term()}
        }
  def command_bases(%BindingSetActivation{} = activation, source_ids),
    do: SpacecraftBindings.command_bases(activation, source_ids)

  @doc "`%{spacecraft_id => pin}` for the affected craft among `spacecraft_ids` (`WithdrawnPins.for_spacecraft/4`)."
  @spec withdrawn_pins(binary(), binary(), [binary()], map() | nil) :: %{
          binary() => WithdrawnPins.pin()
        }
  def withdrawn_pins(organization_id, mission_id, spacecraft_ids, activation \\ nil),
    do: WithdrawnPins.for_spacecraft(organization_id, mission_id, spacecraft_ids, activation)

  @doc "The digest an acknowledgement of these pins covers (`WithdrawnPins.basis/1`)."
  @spec withdrawn_basis(%{binary() => WithdrawnPins.pin()}) :: binary()
  def withdrawn_basis(pins), do: WithdrawnPins.basis(pins)

  @doc "Which spacecraft of the mission are on a revision whose approval was withdrawn, by revision."
  @spec withdrawn_affected(binary(), binary()) :: %{binary() => [binary()]}
  def withdrawn_affected(organization_id, mission_id),
    do: WithdrawnPins.affected(organization_id, mission_id)

  @doc "Whether the revision is in the mission's running fleet (`ApprovalGate.running?/3`)."
  @spec revision_running?(binary(), binary(), binary()) :: boolean()
  def revision_running?(organization_id, mission_id, revision_id),
    do: ApprovalGate.running?(organization_id, mission_id, revision_id)

  @doc "The revision a new approval is compared against by default (`ApprovalGate.default_baseline/3`)."
  @spec default_baseline(binary(), binary(), binary()) :: binary() | nil
  def default_baseline(organization_id, mission_id, revision_id),
    do: ApprovalGate.default_baseline(organization_id, mission_id, revision_id)

  @doc "Withdraws a revision's approval (`Withdrawal.withdraw/5`)."
  @spec withdraw_approval(Scope.t(), binary(), binary(), term(), keyword()) ::
          {:ok, term()} | {:error, term()}
  def withdraw_approval(%Scope{} = scope, mission_id, revision_id, reason, opts \\ []),
    do: Withdrawal.withdraw(scope, mission_id, revision_id, reason, opts)
end
