defmodule Cadence.MissionRuntime.IngressArchive.Postgres do
  @moduledoc """
  Compatibility ingress archive backend backed by the `ingress_raw_evidence`
  table.
  """

  import Ecto.Query

  alias Ecto.Multi

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.IngressArchive.{Batch, Receipt, ScopeFilter}
  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.MissionRuntime.Replay.Contracts.Scope
  alias Cadence.Platform.OrganizationScope
  alias Cadence.Platform.Repo

  @behaviour Cadence.MissionRuntime.IngressArchive

  @impl true
  def child_spec(_opts), do: nil

  @impl true
  def persist_raw_evidence_multi(%Multi{} = multi, %RawEvidence{} = raw_evidence) do
    persist_raw_evidence_multi(multi, raw_evidence, configured_backend_opts())
  end

  @impl true
  def persist_raw_evidence_multi(%Multi{} = multi, %RawEvidence{} = raw_evidence, backend_opts)
      when is_list(backend_opts) do
    Multi.insert(
      multi,
      {:raw_evidence, raw_evidence.evidence_id},
      RawEvidenceRow.changeset(raw_evidence),
      on_conflict: :nothing,
      conflict_target: [:evidence_id]
    )
  end

  @impl true
  def persist_raw_evidence(raw_evidence),
    do: persist_raw_evidence(raw_evidence, configured_backend_opts())

  @impl true
  def persist_raw_evidence(%RawEvidence{}, backend_opts) when is_list(backend_opts), do: :ok

  @impl true
  def persist_batch(%Batch{} = batch) do
    persist_batch(batch, configured_backend_opts())
  end

  @impl true
  def persist_batch(%Batch{} = batch, backend_opts) when is_list(backend_opts) do
    repo = repo(backend_opts)
    inserted_at = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    mission_id = batch.raw_evidences |> List.first() |> Map.fetch!(:mission_id)
    organization_id = OrganizationScope.organization_id_for_mission(mission_id)

    rows =
      Enum.map(batch.raw_evidences, fn %RawEvidence{} = raw_evidence ->
        RawEvidenceRow.insert_attrs(raw_evidence, organization_id, inserted_at)
      end)

    case repo.insert_all(RawEvidenceRow, rows,
           on_conflict: :nothing,
           conflict_target: [:evidence_id]
         ) do
      {count, _rows} when count == length(rows) ->
        {:ok, Receipt.for_batch(batch, :durable)}

      {_count, _rows} ->
        if persisted_evidence_ids?(batch.raw_evidences, repo) do
          {:ok, Receipt.for_batch(batch, :durable)}
        else
          {:error, {:raw_archive_insert_mismatch, batch.batch_id}}
        end
    end
  end

  @impl true
  def persist_raw_evidences(raw_evidences) when is_list(raw_evidences) do
    persist_raw_evidences(raw_evidences, configured_backend_opts())
  end

  @impl true
  def persist_raw_evidences(raw_evidences, backend_opts)
      when is_list(raw_evidences) and is_list(backend_opts) do
    case Enum.all?(raw_evidences, &match?(%RawEvidence{}, &1)) do
      true -> :ok
      false -> {:error, :invalid_raw_evidence_batch}
    end
  end

  @impl true
  def fetch_raw_evidences(mission_id, %Scope{} = scope) when is_binary(mission_id) do
    fetch_raw_evidences(mission_id, scope, configured_backend_opts())
  end

  @impl true
  def fetch_raw_evidences(mission_id, %Scope{} = scope, backend_opts)
      when is_binary(mission_id) and is_list(backend_opts) do
    repo = repo(backend_opts)

    raw_evidences =
      RawEvidenceRow
      |> where([row], row.mission_id == ^mission_id)
      |> maybe_filter_scope(scope)
      |> order_by([row], asc: row.receipt_time, asc: row.evidence_id)
      |> ScopeFilter.limit_rows(scope.limit)
      |> repo.all()
      |> Enum.map(&RawEvidenceRow.to_domain/1)

    case scope.evidence_ids do
      evidence_ids when is_list(evidence_ids) and evidence_ids != [] ->
        ordered = ScopeFilter.order_by_ids(raw_evidences, evidence_ids)

        if length(ordered) == length(Enum.uniq(evidence_ids)) do
          {:ok, ordered}
        else
          found_ids = MapSet.new(Enum.map(ordered, & &1.evidence_id))

          missing_evidence_ids =
            evidence_ids
            |> Enum.uniq()
            |> Enum.reject(&MapSet.member?(found_ids, &1))

          {:error, {:evidence_not_found, missing_evidence_ids}}
        end

      _other ->
        case raw_evidences do
          [] -> {:error, :empty_replay_scope}
          _ -> {:ok, raw_evidences}
        end
    end
  end

  @impl true
  def flush(mission_id), do: flush(mission_id, configured_backend_opts())

  @impl true
  def flush(_mission_id, backend_opts) when is_list(backend_opts), do: :ok

  @impl true
  def reset do
    reset(configured_backend_opts())
  end

  @impl true
  def reset(backend_opts) when is_list(backend_opts) do
    repo = repo(backend_opts)
    _ = repo.delete_all(RawEvidenceRow)
    :ok
  end

  @impl true
  def stats(mission_id), do: stats(mission_id, configured_backend_opts())

  @impl true
  def stats(_mission_id, backend_opts) when is_list(backend_opts) do
    %{
      queue_depth: 0,
      oldest_buffered_age_ms: 0,
      flush_count: 0,
      flush_failure_count: 0,
      last_flush_error: nil,
      flushed_count: 0,
      segment_count: 0,
      flush_total_us: 0,
      avg_flush_us: 0.0,
      flushed_bytes_total: 0,
      avg_segment_bytes: 0.0
    }
  end

  @impl true
  def reset_stats(mission_id), do: reset_stats(mission_id, configured_backend_opts())

  @impl true
  def reset_stats(_mission_id, backend_opts) when is_list(backend_opts), do: :ok

  defp maybe_filter_scope(query, %Scope{} = scope) do
    query
    |> maybe_filter_evidence_ids(scope.evidence_ids)
    |> ScopeFilter.window_and_source(scope)
    |> maybe_filter_realized_contact_id(scope.realized_contact_id)
    |> maybe_filter_metadata_match(scope.metadata_match)
  end

  defp maybe_filter_evidence_ids(query, nil), do: query

  defp maybe_filter_evidence_ids(query, evidence_ids)
       when is_list(evidence_ids) and evidence_ids != [] do
    unique_evidence_ids = Enum.uniq(evidence_ids)
    where(query, [row], row.evidence_id in ^unique_evidence_ids)
  end

  defp maybe_filter_realized_contact_id(query, nil), do: query

  defp maybe_filter_realized_contact_id(query, realized_contact_id)
       when is_binary(realized_contact_id) do
    where(
      query,
      [row],
      fragment("? ->> 'realized_contact_id' = ?", row.metadata, ^realized_contact_id)
    )
  end

  defp maybe_filter_metadata_match(query, nil), do: query

  defp maybe_filter_metadata_match(query, metadata_match)
       when is_map(metadata_match) and map_size(metadata_match) > 0 do
    Enum.reduce(metadata_match, query, fn {key, value}, acc ->
      where(acc, [row], fragment("? ->> ? = ?", row.metadata, ^to_string(key), ^to_string(value)))
    end)
  end

  defp maybe_filter_metadata_match(query, _metadata_match), do: query

  defp persisted_evidence_ids?(raw_evidences, repo) do
    expected_ids = raw_evidences |> Enum.map(& &1.evidence_id) |> MapSet.new()
    evidence_ids = MapSet.to_list(expected_ids)

    found_ids =
      RawEvidenceRow
      |> where([row], row.evidence_id in ^evidence_ids)
      |> select([row], row.evidence_id)
      |> repo.all()
      |> MapSet.new()

    MapSet.equal?(found_ids, expected_ids)
  end

  defp configured_backend_opts do
    Application.get_env(:cadence_mission_runtime, :ingress_archive, [])
  end

  defp repo(backend_opts), do: Keyword.get(backend_opts, :repo, Repo)
end
