defmodule Cadence.Commanding.Queue.ActiveBasis do
  @moduledoc """
  The command authoring basis of the active generation: Control's read of what a command resolves
  against (the generation, each spacecraft's command plan, bindings and catalog).

  Authoring receives bounded immutable command artifacts and an exact generation token while the
  generation's read lock remains held through the callback. Management validates a request
  against the snapshot this module builds; it never reads the generation itself. This adapter
  exposes no activation mutation or runtime process operation.
  """

  alias Cadence.Commanding.Requests.Contracts.AuthoringIdentity
  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.ModelPromotion
  alias Cadence.Fleet.Snapshot
  alias Cadence.Semantics.MissionModelPlanDecoder

  @doc """
  Runs `operation` on the command authoring snapshot of the active generation while the
  generation lock is held.
  """
  def with_command_catalog(organization_id, mission_id, operation) do
    ActivationGenerations.with_locked_command_basis(organization_id, mission_id, fn activation ->
      with {:ok, snapshot} <- command_snapshot(activation), do: operation.(snapshot)
    end)
  end

  @doc """
  The same snapshot as `with_command_catalog/3`, read **without** the activation
  lock, for long read-only validation (group preflight). Its `token` identifies
  the generation, so a later locked step can check nothing changed in between.
  """
  def command_catalog_snapshot(organization_id, mission_id) do
    with {:ok, activation} <-
           ActivationGenerations.fetch_active_activation(organization_id, mission_id),
         do: command_snapshot(activation)
  end

  defp command_snapshot(activation) do
    with {:ok, basis} <- ModelPromotion.command_authoring_basis(activation),
         {:ok, catalog} <- MissionModelPlanDecoder.command_authoring_catalog(basis.runtime_plans),
         {:ok, resolved_against} <- command_identity(activation, basis) do
      {:ok,
       %{
         basis: basis,
         catalog: catalog,
         activation_id: activation.activation_id,
         activation: activation,
         generation: activation.generation,
         token: AuthoringIdentity.digest({:command_basis, resolved_against})
       }}
    end
  end

  # What a command resolves against, not the activation as a whole (#1107): each craft's command
  # plan, configuration revision and bindings. A generation that leaves those alone (a monitoring
  # apply, which moves craft to a new head revision with the same command plan) leaves the token
  # equal, so it doesn't void a pending GO or a create in flight; a change to any of them changes
  # it. Model approval isn't in it (`ModelApprovalGate` reads the effective statuses).
  defp command_identity(%{metadata: metadata} = activation, basis) do
    if Snapshot.fleet?(metadata) do
      with {:ok, digest} <- Snapshot.command_digest(metadata), do: {:ok, {:fleet, digest}}
    else
      # A single-model activation has no per-craft entries to narrow to, and a monitoring apply
      # only moves a fleet: any new generation of it voids pending work, as before #1107.
      {:ok, {:single, activation.activation_id, basis.runtime_plans.command.plan_id}}
    end
  end

  def fetch_command_runtime_basis(organization_id, mission_id, source_endpoint_id) do
    with {:ok, activation} <-
           ActivationGenerations.fetch_active_activation(organization_id, mission_id) do
      if Snapshot.fleet?(activation.metadata),
        do: command_runtime_basis(activation, source_endpoint_id),
        else: ModelPromotion.runtime_basis(activation)
    end
  end

  defp command_runtime_basis(activation, source) do
    case Snapshot.entry_for_source(activation.metadata, source) do
      {:ok, %{"commanding_enabled" => true}} ->
        ModelPromotion.source_runtime_basis(activation, source)

      _ ->
        {:error, :spacecraft_commanding_not_active}
    end
  end

  @doc """
  `fetch_command_runtime_basis/3` for many source endpoints: `%{source_endpoint_id => {:ok, basis} |
  {:error, reason}}`. The active generation is one read, and on a fleet activation the entries are
  one read and each distinct model is loaded once, not once per endpoint.
  """
  @spec fetch_command_runtime_bases(binary(), binary(), [binary() | nil]) :: %{
          (binary() | nil) => {:ok, map()} | {:error, term()}
        }
  def fetch_command_runtime_bases(_organization_id, _mission_id, []), do: %{}

  def fetch_command_runtime_bases(organization_id, mission_id, source_endpoint_ids) do
    ids = Enum.uniq(source_endpoint_ids)

    case ActivationGenerations.fetch_active_activation(organization_id, mission_id) do
      {:ok, activation} ->
        if Snapshot.fleet?(activation.metadata) do
          ModelPromotion.command_runtime_bases(activation, ids)
        else
          shared = ModelPromotion.runtime_basis(activation)
          Map.new(ids, &{&1, shared})
        end

      {:error, _reason} = error ->
        Map.new(ids, &{&1, error})
    end
  end

  @doc """
  The basis of many targets: `%{source_endpoint_id => {:ok, snapshot} | {:error, reason}}`.
  On a fleet activation the entries are one read, and each distinct model is loaded and its
  catalog decoded once, not once per target.
  """
  def for_targets(%{activation: %{metadata: metadata} = activation} = snapshot, targets) do
    ids = Enum.map(targets, & &1.source_endpoint_id)

    if Snapshot.fleet?(metadata) do
      bases = ModelPromotion.command_bases(activation, ids)

      catalogs =
        bases
        |> Map.values()
        |> Enum.flat_map(fn
          {:ok, basis} -> [basis]
          {:error, _reason} -> []
        end)
        |> Enum.uniq_by(&{&1.mission_model_revision_id, &1.mission_model_content_sha256})
        |> Map.new(
          &{{&1.mission_model_revision_id, &1.mission_model_content_sha256},
           MissionModelPlanDecoder.command_authoring_catalog(&1.runtime_plans)}
        )

      Map.new(ids, fn id ->
        {id, with_catalog(snapshot, Map.fetch!(bases, id), catalogs)}
      end)
    else
      Map.new(ids, &{&1, {:ok, snapshot}})
    end
  end

  def for_targets(snapshot, targets),
    do: Map.new(targets, &{&1.source_endpoint_id, {:ok, snapshot}})

  @doc """
  `for_targets/2` over `snapshot`, the function Management's request validation takes to learn the
  basis of each target it reads (it does not read the generation itself).
  """
  @spec bases_for(map()) :: ([map()] -> %{binary() => {:ok, map()} | {:error, term()}})
  def bases_for(snapshot), do: &for_targets(snapshot, &1)

  defp with_catalog(_snapshot, {:error, reason}, _catalogs), do: {:error, reason}

  defp with_catalog(snapshot, {:ok, basis}, catalogs) do
    case Map.fetch!(
           catalogs,
           {basis.mission_model_revision_id, basis.mission_model_content_sha256}
         ) do
      {:ok, catalog} -> {:ok, %{snapshot | basis: basis, catalog: catalog}}
      {:error, reason} -> {:error, reason}
    end
  end
end
