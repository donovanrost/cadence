defmodule Cadence.Commanding.Queue.RequestBasis do
  @moduledoc """
  Resolves the command plan a stored request runs against, from the active generation: the basis
  its command was validated on, kept exact (the same revision, or another revision with the very
  command plan it pinned). Release, encoding previews and the command screens read it. Validating
  a new request is Management's (`Cadence.Commanding.Requests.RequestValidation`).
  """

  alias Cadence.Catalog.Command.Compiler.{OperationalBinding, RuntimeDefinition}
  alias Cadence.Commanding.Queue.ActiveBasis
  alias Cadence.Platform.JsonDocument
  alias Cadence.Semantics.MissionModelPlanDecoder

  @spec resolve_basis(binary(), binary(), binary(), binary()) ::
          {:ok,
           %{
             runtime_definition: RuntimeDefinition.t(),
             constraint_plans: [Cadence.Catalog.Command.Compiler.ConstraintPlan.t()],
             verifier_plans: [Cadence.Catalog.Command.Compiler.VerifierPlan.t()],
             operational_binding: OperationalBinding.t(),
             mission_model_revision_id: binary(),
             runtime_plan_id: binary()
           }}
          | {:error, term()}
  def resolve_basis(organization_id, mission_id, mission_model_revision_id, command_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(mission_model_revision_id) and is_binary(command_id) do
    resolve_basis(organization_id, mission_id, mission_model_revision_id, command_id, nil)
  end

  def resolve_basis(
        organization_id,
        mission_id,
        mission_model_revision_id,
        command_id,
        source_endpoint_id,
        pinned_plan_id \\ nil
      ) do
    organization_id
    |> resolve_bases(
      mission_id,
      mission_model_revision_id,
      [command_id],
      source_endpoint_id,
      pinned_plan_id
    )
    |> Map.fetch!(command_id)
  end

  @doc """
  `resolve_basis/6` for a stored request (its row or domain value): the revision, command and
  source endpoint it was validated on, and the command plan it pinned (#1107).
  """
  def resolve_basis_of(organization_id, mission_id, request) do
    resolve_basis(
      organization_id,
      mission_id,
      request.mission_model_revision_id,
      request.command_id,
      request.source_endpoint_ref,
      pinned_plan_id(request)
    )
  end

  @doc "The command plan id a request pinned when it was validated (`nil` for one that didn't)."
  def pinned_plan_id(%{metadata: %{"validation_basis" => %{"runtime_plan_id" => id}}}), do: id

  def pinned_plan_id(%{metadata_document: document}) when is_map(document),
    do: pinned_plan_id(%{metadata: JsonDocument.unwrap_value(document)})

  def pinned_plan_id(_request), do: nil

  @doc """
  `resolve_basis/5` for several commands of one revision and endpoint: the active basis (the
  activation, the revision and its plans) is read once, and each command is decoded from it.
  `%{command_id => result}`, each result what `resolve_basis/5` returns for that command.
  """
  @spec resolve_bases(binary(), binary(), binary(), [binary()], binary() | nil, binary() | nil) ::
          %{binary() => {:ok, map()} | {:error, term()}}
  def resolve_bases(
        organization_id,
        mission_id,
        revision_id,
        command_ids,
        source_endpoint_id,
        pinned_plan_id \\ nil
      ) do
    organization_id
    |> ActiveBasis.fetch_command_runtime_basis(mission_id, source_endpoint_id)
    |> resolve_commands(command_ids, revision_id, pinned_plan_id)
  end

  defp resolve_commands(runtime_result, command_ids, revision_id, pinned_plan_id) do
    with {:ok, %{runtime_plans: plans} = runtime_basis} <- runtime_result,
         :ok <- exact_revision(runtime_basis, revision_id, pinned_plan_id) do
      Map.new(command_ids, fn command_id ->
        {command_id, command_resolved(plans, command_id, runtime_basis)}
      end)
    else
      {:error, _reason} = error -> Map.new(command_ids, &{&1, error})
    end
  end

  defp command_resolved(plans, command_id, runtime_basis) do
    with {:ok, basis} <- MissionModelPlanDecoder.command_basis(plans, command_id) do
      {:ok,
       basis
       |> Map.put(:mission_model_revision_id, runtime_basis.mission_model_revision_id)
       |> Map.put(:runtime_plan_id, basis.plan_id)
       |> Map.delete(:plan_id)}
    end
  end

  @doc """
  The basis of each distinct (pinned revision, command) among `requests`: `%{{revision, command}
  => result}`. The active generation, its entries and each distinct model are read once for all of
  them (`ActiveBasis.fetch_command_runtime_bases/3`), not once per endpoint; each request is
  checked against the basis of its own endpoint, as `resolve_basis/6` does.
  """
  @spec resolve_keyed(binary(), binary(), [map()]) :: %{{binary(), binary()} => term()}
  def resolve_keyed(organization_id, mission_id, requests) do
    firsts =
      requests
      |> Enum.uniq_by(&{&1.mission_model_revision_id, &1.command_id})
      |> Enum.group_by(
        &{&1.mission_model_revision_id, &1.source_endpoint_ref, pinned_plan_id(&1)}
      )

    runtime_bases =
      ActiveBasis.fetch_command_runtime_bases(
        organization_id,
        mission_id,
        firsts |> Map.keys() |> Enum.map(&elem(&1, 1))
      )

    Enum.reduce(firsts, %{}, fn {{revision, endpoint, pinned}, same}, acc ->
      commands = Enum.map(same, & &1.command_id)

      runtime_bases
      |> Map.fetch!(endpoint)
      |> resolve_commands(commands, revision, pinned)
      |> Enum.reduce(acc, fn {command, result}, acc ->
        Map.put(acc, {revision, command}, result)
      end)
    end)
  end

  # The revision a request was validated on is still the one its craft runs, or (#1107) its craft
  # runs another revision whose command plan is exactly the one the request pinned: a monitoring
  # apply moves craft to a new head revision, and a head reuses its base's command plan unchanged
  # (same plan id), so what a command encodes and verifies against is the same, and a request
  # already queued can still release. Never "the same base": only an equal command plan id.
  defp exact_revision(%{mission_model_revision_id: revision_id}, revision_id, _pinned), do: :ok

  defp exact_revision(
         %{mission_model_revision_id: active, runtime_plans: %{command: %{plan_id: plan_id}}},
         requested,
         pinned
       ) do
    if is_binary(pinned) and pinned == plan_id,
      do: :ok,
      else: {:error, {:mission_model_revision_mismatch, requested, active}}
  end

  defp exact_revision(%{mission_model_revision_id: active}, requested, _pinned),
    do: {:error, {:mission_model_revision_mismatch, requested, active}}

  defp exact_revision(%{}, requested, _pinned),
    do: {:error, {:mission_model_revision_not_active, requested}}
end
