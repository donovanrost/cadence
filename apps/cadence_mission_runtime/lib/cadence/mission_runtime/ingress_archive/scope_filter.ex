defmodule Cadence.MissionRuntime.IngressArchive.ScopeFilter do
  @moduledoc """
  The replay-scope query clauses both ingress index backends share: receipt window, spacecraft,
  source, row limit, and the order a by-id fetch returns. Each backend keeps what differs (how it
  matches evidence ids, contacts and metadata).

  Queries must name their row binding first (`[row]`) and have `receipt_time`, `spacecraft_id`
  and `source_ref` columns.
  """

  import Ecto.Query

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Replay.Contracts.Scope

  @spec window_and_source(Ecto.Queryable.t(), Scope.t()) :: Ecto.Query.t()
  def window_and_source(query, %Scope{} = scope) do
    query
    |> from_receipt_time(scope.from_receipt_time)
    |> to_receipt_time(scope.to_receipt_time)
    |> spacecraft(scope.spacecraft_id)
    |> source_ref(scope.source_ref)
  end

  @spec limit_rows(Ecto.Queryable.t(), pos_integer() | nil) :: Ecto.Query.t()
  def limit_rows(query, nil), do: query
  def limit_rows(query, limit), do: limit(query, ^limit)

  @doc "`raw_evidences` in the order of `evidence_ids` (duplicates ignored)."
  @spec order_by_ids([RawEvidence.t()], [binary()]) :: [RawEvidence.t()]
  def order_by_ids(raw_evidences, evidence_ids) do
    evidence_order = Map.new(Enum.with_index(Enum.uniq(evidence_ids)))

    Enum.sort_by(raw_evidences, fn %RawEvidence{} = raw_evidence ->
      Map.fetch!(evidence_order, raw_evidence.evidence_id)
    end)
  end

  defp from_receipt_time(query, nil), do: query

  defp from_receipt_time(query, %DateTime{} = from),
    do: where(query, [row], row.receipt_time >= ^from)

  defp to_receipt_time(query, nil), do: query
  defp to_receipt_time(query, %DateTime{} = to), do: where(query, [row], row.receipt_time <= ^to)

  defp spacecraft(query, nil), do: query

  defp spacecraft(query, spacecraft_id) when is_binary(spacecraft_id),
    do: where(query, [row], row.spacecraft_id == ^spacecraft_id)

  defp source_ref(query, nil), do: query

  defp source_ref(query, source_ref) when is_binary(source_ref),
    do: where(query, [row], row.source_ref == ^source_ref)
end
