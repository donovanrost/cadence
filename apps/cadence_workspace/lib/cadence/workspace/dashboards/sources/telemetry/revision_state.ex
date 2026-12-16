defmodule Cadence.Workspace.Dashboards.Sources.Telemetry.RevisionState do
  @moduledoc false

  alias Cadence.Contribution.Dashboards.{DataLinks, Frame, PlannedSourceRequest}

  alias Cadence.Workspace.Dashboards.{
    ResolveWarning,
    RuntimeCacheKey,
    TelemetryActions,
    TelemetryRevisionSummary
  }

  alias Cadence.Telemetry.Storage.Contracts.ObservationIdentityDependency

  @doc """
  Annotates each frame with the revision state of the observation identities on its samples.
  `states_by_id` is what `Data.TelemetryQuery` read for them in one batch; each frame comes with
  the identity ids of its own samples.
  """
  @spec resolve(
          [{Frame.t(), [binary()]}],
          %{optional(binary()) => struct()},
          PlannedSourceRequest.t()
        ) :: {[Frame.t()], [ResolveWarning.t()]}
  def resolve(frames_with_identity_ids, states_by_id, %PlannedSourceRequest{} = request)
      when is_list(frames_with_identity_ids) and is_map(states_by_id) do
    case Enum.flat_map(frames_with_identity_ids, &elem(&1, 1)) do
      [] ->
        {Enum.map(frames_with_identity_ids, &elem(&1, 0)), []}

      _ids ->
        frames_with_identity_ids
        |> Enum.map(&annotate_frame(&1, states_by_id, request))
        |> then(fn annotated ->
          {
            Enum.map(annotated, &elem(&1, 0)),
            annotated |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq_by(&warning_key/1)
          }
        end)
    end
  end

  @spec dependency([Frame.t()]) :: map() | nil
  def dependency(frames) when is_list(frames) do
    dependencies =
      frames
      |> Enum.map(fn
        %Frame{meta: %{telemetry_revision_dependency: dependency}} when is_map(dependency) ->
          dependency

        _frame ->
          nil
      end)
      |> Enum.reject(&is_nil/1)

    case dependencies do
      [] ->
        nil

      [dependency] ->
        dependency

      dependencies ->
        %{
          kind: :telemetry_observation_identity_state_set,
          fingerprint:
            "telemetry-revision-set:" <>
              RuntimeCacheKey.fingerprint(dependencies),
          dependencies: dependencies
        }
    end
  end

  # The summary counts state rows; the dependency covers every identity on the frame's samples,
  # with or without a row (first-seen rule, 11-17), so RuntimeCache invalidates on a later
  # decision about any of them.
  defp annotate_frame({%Frame{} = frame, identity_ids}, states_by_id, request) do
    states =
      identity_ids
      |> Enum.map(&Map.get(states_by_id, &1))
      |> Enum.reject(&is_nil/1)

    dependency = ObservationIdentityDependency.from_states(states, identity_ids)

    summary =
      states
      |> TelemetryRevisionSummary.from_identity_states()
      |> Map.merge(%{dependency: dependency, dependency_fingerprint: dependency.fingerprint})

    frame = put_summary(frame, summary, identity_ids)
    {frame, warnings(request, frame, summary)}
  end

  defp put_summary(%Frame{} = frame, _summary, []), do: frame

  defp put_summary(%Frame{} = frame, %{identity_count: 0} = summary, _identity_ids) do
    %Frame{
      frame
      | meta: Map.put(frame.meta, :telemetry_revision_dependency, summary.dependency)
    }
  end

  defp put_summary(%Frame{} = frame, summary, _identity_ids) do
    warning_codes =
      frame.meta
      |> Map.get(:warning_codes, [])
      |> Kernel.++(summary.warning_codes)
      |> Enum.uniq()

    %Frame{
      frame
      | meta:
          frame.meta
          |> Map.put(:revision_state, summary)
          |> Map.put(:telemetry_revision_dependency, summary.dependency)
          |> merge_evidence(Map.get(summary, :evidence, []))
          |> Map.put(:warning_codes, warning_codes)
    }
  end

  defp warnings(_request, _frame, %{identity_count: 0}), do: []

  defp warnings(%PlannedSourceRequest{} = request, %Frame{} = frame, summary) do
    Enum.map(summary.warning_codes, fn code ->
      %ResolveWarning{
        code: code,
        severity: :warning,
        scope: :frame,
        frame_id: frame.frame_id,
        message: warning_message(code),
        details:
          summary
          |> Map.drop([:warning_codes])
          |> Map.merge(%{
            source_request_id: request.request_id,
            observable_id: frame.meta[:observable_id],
            point_id: frame.meta[:point_id]
          })
          |> put_warning_actions(request, frame.meta[:observable_id]),
        links: DataLinks.request_observable_links(request, source: :warning)
      }
    end)
  end

  defp warning_message(:conflicting_observations),
    do: "Telemetry range contains unresolved observation conflicts"

  defp warning_message(:corrected_range),
    do: "Telemetry range contains corrected observations"

  defp warning_message(:advisory_backfill),
    do: "Telemetry range contains advisory or backfilled observations"

  defp warning_message(:mixed_revisions),
    do: "Telemetry range contains multiple observation revision states"

  defp warning_message(code), do: "Telemetry range contains #{code}"

  defp put_warning_actions(details, %PlannedSourceRequest{} = request, observable_id) do
    actions =
      TelemetryActions.explore_actions(request, observable_id, [],
        source: :warning,
        action_id: "telemetry-warning-explore:#{request.request_id}:#{observable_id || "unknown"}"
      )

    existing_actions = List.wrap(Map.get(details, :actions))

    if existing_actions == [] and actions == [] do
      details
    else
      Map.put(details, :actions, merge_actions(existing_actions, actions))
    end
  end

  defp merge_actions(existing_actions, new_actions) do
    existing_actions
    |> Kernel.++(new_actions)
    |> Enum.uniq_by(fn
      %{action_id: action_id} when is_binary(action_id) -> action_id
      %{target: target, query: query} -> {target, query}
      action -> action
    end)
  end

  defp merge_evidence(meta, []) when is_map(meta), do: meta

  defp merge_evidence(meta, evidence) when is_map(meta) and is_list(evidence) do
    Map.put(
      meta,
      :evidence,
      (List.wrap(Map.get(meta, :evidence)) ++ evidence)
      |> Enum.uniq_by(&evidence_identity/1)
    )
  end

  defp evidence_identity(%{kind: kind, id: id}), do: {kind, id}
  defp evidence_identity(ref), do: ref

  defp warning_key(%ResolveWarning{} = warning) do
    {warning.code, warning.scope, warning.frame_id, warning.field_name}
  end
end
