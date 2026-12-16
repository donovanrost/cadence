defmodule Cadence.MissionRuntime.MissionGenerations do
  @moduledoc """
  Public data-plane command and observation boundary for mission generations.
  """

  import Kernel, except: [apply: 2]

  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.Contracts.GenerationApplied
  alias Cadence.MissionRuntime.Engine.Contracts.MissionRuntimeSpec
  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.MissionAdmission
  alias Cadence.MissionRuntime.Engine.MissionCoordinator
  alias Cadence.MissionRuntime.Engine.MissionRuntime
  alias Cadence.MissionRuntime.Engine.PartitionOwner
  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.MissionRuntime.Protocol.Contracts.UpdateScidRoutes
  alias Cadence.Platform.Drain

  @spec apply(MissionRuntimeSpec.t()) :: {:ok, GenerationApplied.t()} | {:error, term()}
  def apply(%MissionRuntimeSpec{} = spec) do
    apply(ProcessNamespace.default(), spec)
  end

  @spec apply(ProcessNamespace.t(), MissionRuntimeSpec.t()) ::
          {:ok, GenerationApplied.t()} | {:error, term()}
  def apply(%ProcessNamespace{} = process_namespace, %MissionRuntimeSpec{} = spec) do
    cond do
      Drain.draining?() ->
        {:error, :cadence_draining}

      Process.whereis(process_namespace.mission_supervisor) ->
        with {:ok, _mission_runtime} <-
               Engine.ensure_mission_started(process_namespace, spec.mission_id) do
          MissionCoordinator.apply_spec(process_namespace, spec)
        end

      true ->
        {:error, :data_plane_not_running}
    end
  end

  @doc """
  Hands the mission the routes control built from the craft's SCIDs (`ScidRoutesBasis`). The mission
  keeps the newest by `issued_at` (the same routes again change nothing) and its running source
  endpoint partitions take it at once; a partition that starts later reads it where it reads its
  generation. Control calls it before it applies a generation, so the first partition of that
  generation starts with routes.
  """
  @spec update_scid_routes(UpdateScidRoutes.t()) ::
          {:ok, :newer | :unchanged | :older} | {:error, term()}
  def update_scid_routes(%UpdateScidRoutes{} = update),
    do: update_scid_routes(ProcessNamespace.default(), update)

  @spec update_scid_routes(ProcessNamespace.t(), UpdateScidRoutes.t()) ::
          {:ok, :newer | :unchanged | :older} | {:error, term()}
  def update_scid_routes(
        %ProcessNamespace{} = process_namespace,
        %UpdateScidRoutes{basis: basis} = update
      ) do
    cond do
      basis.mission_id != update.mission_id or basis.organization_id != update.organization_id ->
        {:error, :scid_routes_scope_mismatch}

      Drain.draining?() ->
        {:error, :cadence_draining}

      not is_pid(Process.whereis(process_namespace.mission_supervisor)) ->
        {:error, :data_plane_not_running}

      true ->
        hold_scid_routes(process_namespace, update)
    end
  end

  defp hold_scid_routes(process_namespace, %UpdateScidRoutes{basis: basis} = update) do
    with {:ok, _mission_runtime} <-
           Engine.ensure_mission_started(process_namespace, update.mission_id) do
      verdict =
        MissionAdmission.put_scid_routes(
          MissionRuntime.admission_name(process_namespace, update.mission_id),
          basis
        )

      if verdict == :newer, do: push_to_partitions(process_namespace, update.mission_id, basis)
      {:ok, verdict}
    end
  end

  defp push_to_partitions(process_namespace, mission_id, basis) do
    for %PartitionKey{affinity: :source_endpoint} = key <-
          MissionRuntime.partition_keys(process_namespace, mission_id),
        {:ok, owner} <- [PartitionOwner.lookup(process_namespace, mission_id, key)] do
      GenServer.cast(owner, {:scid_routes, basis})
    end

    :ok
  end

  @doc "Observes the last fully applied generation; use rollout_status/2 for current convergence."
  def applied_summary(mission_id) when is_binary(mission_id),
    do: applied_summary(ProcessNamespace.default(), mission_id)

  def applied_summary(%ProcessNamespace{} = process_namespace, mission_id) do
    if mission_id in Engine.running_mission_ids(process_namespace) do
      GenServer.call(
        MissionRuntime.coordinator_name(process_namespace, mission_id),
        :applied_summary
      )
    else
      {:error, :mission_runtime_not_running}
    end
  end

  @doc "Reports desired generation and partition convergence without implying atomic cutover."
  def rollout_status(mission_id), do: rollout_status(ProcessNamespace.default(), mission_id)

  def rollout_status(%ProcessNamespace{} = namespace, mission_id) do
    GenServer.call(MissionRuntime.coordinator_name(namespace, mission_id), :rollout_status)
  end

  @doc "Confirms exact application, waiting for matching work and detecting runtime loss."
  def confirm_applied(%ProcessNamespace{} = process_namespace, mission_id, identity) do
    if Process.whereis(process_namespace.registry) do
      GenServer.call(
        MissionRuntime.coordinator_name(process_namespace, mission_id),
        {:applied_identity, identity},
        :infinity
      )
    else
      :apply_required
    end
  catch
    :exit, {reason, _details} when reason in [:noproc, :normal, :shutdown] -> :apply_required
  end

  @spec applied_spec(binary()) :: {:ok, MissionRuntimeSpec.t()} | {:error, term()}
  def applied_spec(mission_id) when is_binary(mission_id) do
    applied_spec(ProcessNamespace.default(), mission_id)
  end

  @spec applied_spec(ProcessNamespace.t(), binary()) ::
          {:ok, MissionRuntimeSpec.t()} | {:error, term()}
  def applied_spec(%ProcessNamespace{} = process_namespace, mission_id)
      when is_binary(mission_id) do
    if mission_id in Engine.running_mission_ids(process_namespace) do
      MissionCoordinator.active_spec(process_namespace, mission_id)
    else
      {:error, :mission_runtime_not_running}
    end
  end
end
