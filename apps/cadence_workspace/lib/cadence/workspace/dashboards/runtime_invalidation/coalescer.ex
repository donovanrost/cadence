defmodule Cadence.Workspace.Dashboards.RuntimeInvalidation.Coalescer do
  @moduledoc """
  Folds telemetry write facts into one pending invalidation per source key (R48a).

  A telemetry write publishes one `ObservationsCommitted` fact per source key; a busy source
  publishes many in a window. The consumer adds each fact here and flushes the accumulated batch
  once per window, so cache and broadcast work follows the number of source keys and windows, not
  the number of writes or points.

  A batch is the union of the facts' observables and spacecraft (`:all` absorbs, as does a union
  larger than `max_spacecraft_ids/0`) and the hull of their time ranges per axis, with the last
  evidence and commit time. Pure: no process, no timer. The caller arms the timer when `add/2`
  reports a new key, flushes with `fetch/2`, and drops the key with `drop/2` only after the flush
  succeeded, so a failed flush keeps its batch and the next window retries it with whatever
  arrived meanwhile.
  """

  alias Cadence.Telemetry.Storage.Contracts.ObservationsCommitted

  @type key :: {binary() | nil, binary(), binary() | nil, binary() | nil, term(), binary() | nil}

  @type batch :: %{
          key: key(),
          facts: pos_integer(),
          observable_ids: [binary()],
          spacecraft_ids: [binary()] | :all,
          time_ranges: [%{axis: atom(), from: DateTime.t(), to: DateTime.t()}],
          evidence_ref: map(),
          committed_at: DateTime.t()
        }

  defstruct batches: %{}

  @opaque t :: %__MODULE__{batches: %{key() => map()}}

  @doc "An empty accumulator."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc """
  Folds a fact in. Returns `{acc, :new_key}` when the fact opened a batch (the caller arms the
  window timer for `key/1`) and `{acc, :pending}` when a batch for the key was already waiting.
  """
  @spec add(t(), ObservationsCommitted.t()) :: {t(), :new_key | :pending}
  def add(%__MODULE__{batches: batches} = acc, %ObservationsCommitted{} = fact) do
    key = key(fact)

    case Map.fetch(batches, key) do
      {:ok, batch} ->
        {%{acc | batches: Map.put(batches, key, merge(batch, fact))}, :pending}

      :error ->
        {%{acc | batches: Map.put(batches, key, merge(empty(key, fact), fact))}, :new_key}
    end
  end

  @doc "The source key of a fact: organization, mission, data source, binding, realm, replay run."
  @spec key(ObservationsCommitted.t()) :: key()
  def key(%ObservationsCommitted{} = fact) do
    {fact.organization_id, fact.mission_id, fact.data_source_id, fact.binding_id, fact.realm,
     fact.replay_run_id}
  end

  @doc "The pending batch of a key, or `:error` when there is none."
  @spec fetch(t(), key()) :: {:ok, batch()} | :error
  def fetch(%__MODULE__{batches: batches}, key) do
    case Map.fetch(batches, key) do
      {:ok, batch} -> {:ok, finish(batch)}
      :error -> :error
    end
  end

  @doc "Removes the pending batch of a key (after a flush that succeeded)."
  @spec drop(t(), key()) :: t()
  def drop(%__MODULE__{batches: batches} = acc, key),
    do: %{acc | batches: Map.delete(batches, key)}

  @doc "The keys with a pending batch."
  @spec keys(t()) :: [key()]
  def keys(%__MODULE__{batches: batches}), do: Map.keys(batches)

  defp empty(key, fact) do
    %{
      key: key,
      facts: 0,
      observable_ids: MapSet.new(),
      spacecraft_ids: MapSet.new(),
      hulls: %{},
      evidence_ref: fact.evidence_ref,
      committed_at: fact.committed_at
    }
  end

  defp merge(batch, %ObservationsCommitted{} = fact) do
    %{
      batch
      | facts: batch.facts + 1,
        observable_ids: MapSet.union(batch.observable_ids, MapSet.new(fact.observable_ids)),
        spacecraft_ids: union_spacecraft(batch.spacecraft_ids, fact.spacecraft_ids),
        hulls: Enum.reduce(fact.time_ranges, batch.hulls, &widen/2),
        evidence_ref: fact.evidence_ref,
        committed_at: later(batch.committed_at, fact.committed_at)
    }
  end

  defp union_spacecraft(:all, _ids), do: :all
  defp union_spacecraft(_set, :all), do: :all

  defp union_spacecraft(set, ids) do
    union = MapSet.union(set, MapSet.new(ids))
    if MapSet.size(union) > ObservationsCommitted.max_spacecraft_ids(), do: :all, else: union
  end

  defp widen(%{axis: axis, from: from, to: to}, hulls) do
    Map.update(hulls, axis, {from, to}, fn {hull_from, hull_to} ->
      {earlier(hull_from, from), later(hull_to, to)}
    end)
  end

  defp earlier(a, b), do: if(DateTime.compare(a, b) == :gt, do: b, else: a)
  defp later(a, b), do: if(DateTime.compare(a, b) == :lt, do: b, else: a)

  defp finish(batch) do
    %{
      key: batch.key,
      facts: batch.facts,
      observable_ids: batch.observable_ids |> MapSet.to_list() |> Enum.sort(),
      spacecraft_ids: sorted(batch.spacecraft_ids),
      time_ranges:
        batch.hulls
        |> Enum.sort_by(fn {axis, _hull} -> axis end)
        |> Enum.map(fn {axis, {from, to}} -> %{axis: axis, from: from, to: to} end),
      evidence_ref: batch.evidence_ref,
      committed_at: batch.committed_at
    }
  end

  defp sorted(:all), do: :all
  defp sorted(set), do: set |> MapSet.to_list() |> Enum.sort()
end
