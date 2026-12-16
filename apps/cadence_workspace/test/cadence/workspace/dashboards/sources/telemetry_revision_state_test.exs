defmodule Cadence.Workspace.Dashboards.Sources.TelemetryRevisionStateTest do
  use Cadence.DataCase, async: true

  import Cadence.Workspace.Dashboards.Sources.TelemetryFixtures

  alias Cadence.Contribution.Dashboards.{EvidenceRef, Frame}
  alias Cadence.Workspace.Dashboards.ResolveWarning
  alias Cadence.Workspace.Dashboards.Sources.Telemetry

  alias Cadence.Telemetry.Storage.Storage.ObservationIdentityStates.TelemetryObservationIdentityStateRow

  alias Cadence.Platform.Repo
  alias Cadence.TestSupport.TelemetryStub

  # The identity states are read by Data.TelemetryQuery from the observation identity state
  # table, scoped to the query's organization, mission, realm and data source.

  test "adds observation identity revision metadata and warnings to telemetry frames" do
    from_time = ~U[2026-06-17 12:00:00Z]
    to_time = ~U[2026-06-17 12:05:00Z]

    history_fun = fn _organization_id, _mission_id, point_id, _opts ->
      [
        sample(point_id, "sample-canonical", 41, from_time, "evidence-canonical",
          provenance: storage_provenance("identity-canonical")
        ),
        sample(point_id, "sample-conflict", 42, to_time, "evidence-conflict",
          provenance: storage_provenance("identity-conflict")
        )
      ]
    end

    insert_identity_states([
      identity_state("identity-canonical"),
      identity_state("identity-conflict",
        validity_state: :conflict,
        conflict_count: 1,
        decision_event_id: "decision-conflict",
        decided_at: ~U[2026-06-17 12:06:00Z]
      )
    ])

    result =
      resolve_with_stubs(
        source_request(
          time_context: %{axis: :receipt_time, from: from_time, to: to_time},
          sampling: %{mode: :raw_series}
        ),
        history_fun: history_fun
      )

    assert [%Frame{} = frame] = result.frames

    assert frame.meta.revision_state.identity_count == 2
    assert frame.meta.revision_state.conflict_count == 1
    assert frame.meta.revision_state.has_conflicts?
    refute frame.meta.revision_state.has_duplicates?

    assert String.starts_with?(
             frame.meta.revision_state.dependency_fingerprint,
             "telemetry-revision:"
           )

    assert frame.meta.telemetry_revision_dependency == frame.meta.revision_state.dependency

    assert frame.meta.telemetry_revision_dependency.observation_identity_ids == [
             "identity-canonical",
             "identity-conflict"
           ]

    assert result.meta.telemetry_revision_dependency == frame.meta.telemetry_revision_dependency
    assert :conflicting_observations in frame.meta.warning_codes
    assert :mixed_revisions in frame.meta.warning_codes

    assert %EvidenceRef{
             kind: :telemetry_revision_decision_event,
             id: "decision-conflict",
             observed_at: ~U[2026-06-17 12:06:00.000000Z],
             source: :events,
             confidence: :direct
           } in frame.meta.evidence

    assert Enum.map(result.warnings, & &1.code) == [
             :watermark_unknown,
             :conflicting_observations,
             :mixed_revisions
           ]

    assert %ResolveWarning{
             scope: :frame,
             frame_id: "source-request-1:HK.counter",
             details: %{identity_count: 2, conflict_count: 1, point_id: "HK.counter"}
           } = Enum.find(result.warnings, &(&1.code == :conflicting_observations))

    assert result.meta.degraded?
  end

  defp insert_identity_states(states) do
    Enum.each(states, fn state ->
      attrs =
        state
        |> Map.from_struct()
        |> Map.take(TelemetryObservationIdentityStateRow.fields())
        |> Map.update!(:realm, &to_string/1)
        |> Map.update!(:validity_state, &to_string/1)

      %TelemetryObservationIdentityStateRow{
        observation_identity_id: state.observation_identity_id
      }
      |> TelemetryObservationIdentityStateRow.changeset(attrs)
      |> Repo.insert!()
    end)
  end

  defp resolve_with_stubs(request, opts),
    do: Telemetry.resolve(request, TelemetryStub.source_opts(opts))
end
