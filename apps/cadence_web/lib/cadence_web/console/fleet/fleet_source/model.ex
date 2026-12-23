defmodule CadenceWeb.Console.Fleet.FleetSource.Model do
  @moduledoc """
  The pure part of `CadenceWeb.Console.Fleet.FleetSource` (R105a, QA-7301): diffing one read of
  the fleet against the rows the source last sent, once, so no socket diffs the fleet.

  A delta is `%{epoch, version, from, changed, heard, removed, envelope}`: `changed` are the wire
  rows whose fields (other than `last_received_at`) differ, `heard` maps the ids whose only change
  is a newer receipt (reported when `heard_due?`), `removed` the ids that left, and `envelope` the
  mission's envelope of the read (counts, limits, planes; the viewer's commands are the socket's). Applied in `version` order to the rows of
  the snapshot with `apply_delta/2`, deltas reproduce the read's rows.
  """

  @type rows :: %{binary() => map()}
  @type delta :: %{
          epoch: reference(),
          version: pos_integer(),
          from: non_neg_integer(),
          changed: [map()],
          heard: %{binary() => DateTime.t() | nil},
          removed: [binary()],
          envelope: map(),
          tick: boolean()
        }

  @doc """
  Diffs wire rows against the last sent rows. Returns `{changed_rows, heard, removed_ids,
  baseline, compared}`. A row whose only change is `last_received_at` goes into `heard` only when
  `heard_due?`; otherwise the baseline keeps its old row so the change is reported on the next
  tick. `compared` is the number of rows looked at (the source's one diff per read).
  """
  @spec diff(rows(), [map()], boolean()) ::
          {[map()], %{binary() => DateTime.t() | nil}, [binary()], rows(), non_neg_integer()}
  def diff(baseline, rows, heard_due?) do
    {changed, heard, next, compared} =
      Enum.reduce(rows, {[], %{}, %{}, 0}, fn row, {changed, heard, next, compared} ->
        case classify(Map.get(baseline, row.id), row, heard_due?) do
          {:same, kept} ->
            {changed, heard, Map.put(next, row.id, kept), compared + 1}

          :heard ->
            {changed, Map.put(heard, row.id, row.last_received_at), Map.put(next, row.id, row),
             compared + 1}

          :changed ->
            {[row | changed], heard, Map.put(next, row.id, row), compared + 1}
        end
      end)

    removed = baseline |> Map.keys() |> Enum.reject(&Map.has_key?(next, &1)) |> Enum.sort()
    {Enum.reverse(changed), heard, removed, next, compared}
  end

  defp classify(nil, _row, _heard_due?), do: :changed
  defp classify(row, row, _heard_due?), do: {:same, row}

  defp classify(old, row, heard_due?) do
    cond do
      not heard_only?(old, row) -> :changed
      heard_due? -> :heard
      true -> {:same, old}
    end
  end

  defp heard_only?(old, row),
    do: Map.delete(old, :last_received_at) == Map.delete(row, :last_received_at)

  @doc """
  The next position of a source: diffs `shared` (a read, with its `spacecraft` rows) against
  `baseline` and returns `{delta, baseline, compared}`.
  """
  @spec next(rows(), map(), reference(), non_neg_integer(), boolean()) ::
          {delta(), rows(), non_neg_integer()}
  def next(baseline, shared, epoch, version, heard_due?) do
    {changed, heard, removed, rows, compared} = diff(baseline, shared.spacecraft, heard_due?)

    delta = %{
      epoch: epoch,
      version: version + 1,
      from: version,
      changed: changed,
      heard: heard,
      removed: removed,
      envelope: Map.delete(shared, :spacecraft),
      tick: heard_due?
    }

    {delta, rows, compared}
  end

  @doc "Applies a delta to client rows (what a viewer holds): the reference of the equivalence test."
  @spec apply_delta(rows(), delta()) :: rows()
  def apply_delta(rows, delta) do
    rows = Map.drop(rows, delta.removed)
    rows = Enum.reduce(delta.changed, rows, &Map.put(&2, &1.id, &1))

    Enum.reduce(delta.heard, rows, fn {id, at}, acc ->
      case acc do
        %{^id => row} -> Map.put(acc, id, %{row | last_received_at: at})
        _gone -> acc
      end
    end)
  end
end
