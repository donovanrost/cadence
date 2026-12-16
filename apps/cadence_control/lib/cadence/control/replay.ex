defmodule Cadence.Control.Replay do
  @moduledoc """
  Starts and runs replays on behalf of the console and the job queue. Control resolves what a
  replay needs from governed configuration (the binding set of the requested version and the hash
  recorded when that version was activated, and the SCID routes of the mission's source endpoints
  as they are now, built as for the live runtime) into a `MissionRuntime.Replay.Contracts.ReplaySpec`; the
  data plane's `Replay` reads only that.
  """

  alias Cadence.Control.ActivationGenerations
  alias Cadence.Control.ScidRoutes
  alias Cadence.Management.Governance
  alias Cadence.MissionRuntime.Engine.Contracts.SourceRuntimeBases
  alias Cadence.MissionRuntime.MissionGenerations
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis
  alias Cadence.MissionRuntime.Replay
  alias Cadence.MissionRuntime.Replay.Contracts.ReplaySpec
  alias Cadence.MissionRuntime.Replay.Contracts.Run
  alias Cadence.MissionRuntime.Replay.Contracts.Scope

  @doc "Replays the named raw evidence under one binding-set version, synchronously."
  @spec replay_telemetry_evidence(binary(), binary() | [binary()], binary(), pos_integer()) ::
          {:ok, Run.t()} | {:error, term()}
  def replay_telemetry_evidence(mission_id, evidence_id, binding_set_id, version)
      when is_binary(evidence_id),
      do: replay_telemetry_evidence(mission_id, [evidence_id], binding_set_id, version)

  def replay_telemetry_evidence(mission_id, evidence_ids, binding_set_id, version)
      when is_list(evidence_ids) do
    replay_telemetry_scope(
      mission_id,
      Scope.new(%{evidence_ids: evidence_ids}),
      binding_set_id,
      version
    )
  end

  @doc "Replays one scope under one binding-set version, synchronously."
  @spec replay_telemetry_scope(binary(), Scope.t(), binary(), pos_integer()) ::
          {:ok, Run.t()} | {:error, term()}
  def replay_telemetry_scope(mission_id, %Scope{} = scope, binding_set_id, version) do
    Replay.replay_telemetry_scope(
      mission_id,
      scope,
      binding_set_id,
      version,
      resolve(mission_id, binding_set_id, version)
    )
  end

  @doc "The job handler for `:replay_telemetry_scope`: resolves the run's binding set, then runs it."
  @spec execute_enqueued_run(binary()) :: {:ok, Run.t()} | {:error, term()}
  def execute_enqueued_run(replay_run_id) when is_binary(replay_run_id) do
    with {:ok, %Run{} = run} <- Replay.fetch_run(replay_run_id) do
      Replay.execute_enqueued_run(
        replay_run_id,
        resolve(run.mission_id, run.binding_set_id, run.binding_set_version)
      )
    end
  end

  defp resolve(mission_id, binding_set_id, version) do
    with {:ok, binding_set} <- Governance.fetch_binding_set(mission_id, binding_set_id, version) do
      {:ok,
       %ReplaySpec{
         binding_set: binding_set,
         recorded_content_sha256:
           ActivationGenerations.recorded_content_sha256(mission_id, binding_set_id, version),
         scid_routes: scid_routes(mission_id)
       }}
    end
  end

  # The routes the live runtime checks frames against: the source endpoints of the generation
  # applied now. With none running there is nothing to check against (a doubt refuses no frame).
  defp scid_routes(mission_id) do
    with {:ok, %{organization_id: org, source_runtime_bases: %SourceRuntimeBases{} = bases}}
         when is_binary(org) <- MissionGenerations.applied_spec(mission_id),
         sources = SourceRuntimeBases.endpoints(bases),
         routes = ScidRoutes.build_many(org, mission_id, sources, MapSet.new(sources)),
         {:ok, %ScidRoutesBasis{} = basis} <-
           ScidRoutesBasis.new(org, mission_id, DateTime.utc_now(), routes) do
      basis
    else
      _no_generation_running -> nil
    end
  end
end
