defmodule Cadence.Reads.SourceTelemetry.History do
  @moduledoc """
  One operational observable of one non-spacecraft source over a window (#698): a metric as
  `samples` (`{t, value}`), a state as `intervals` (`{state, from, to}`), oldest first.

  The window is read in SQL, scoped to the organization, mission and source (`Reads.SourceTelemetry`),
  and bounded: at most `limit` events (1 to #{5_000}, default #{1_000}); when the window held more,
  the **newest** are kept and `truncated` says so. A state interval ends when the next state begins;
  the last one is open (`to: nil`). The state in force when the window opens (the latest change
  before `from`) is the first interval, from its own time, so the window never starts "unknown"
  when the state was known.
  """

  import Ecto.Query

  alias Cadence.Dashboards.OperationalObservable
  alias Cadence.Reads.SourceTelemetry
  alias Cadence.Reads.SourceTelemetry.{Scope, Value}
  alias Cadence.Repo

  @default_limit 1_000
  @max_limit 5_000

  @spec load(binary(), binary(), binary(), binary(), binary(), map()) ::
          {:ok, map()} | {:error, :source_not_found | :observable_not_found}
  def load(organization_id, mission_id, kind, source_id, observable_id, filters) do
    with :ok <- Scope.verify(organization_id, mission_id, kind, source_id),
         {:ok, definition} <- observable(observable_id) do
      limit = page_size(filters[:limit])

      events =
        organization_id
        |> events(mission_id, kind, source_id, observable_id)
        |> SourceTelemetry.within(filters.from, filters.to)
        |> order_by([e], desc: e.occurred_at, desc: e.event_id)
        |> limit(^(limit + 1))
        |> select_event()
        |> Repo.all()
        |> Enum.map(&SourceTelemetry.unwrap/1)

      truncated? = length(events) > limit
      events = events |> Enum.take(limit) |> Enum.reverse()

      {:ok,
       %{
         observable: observable_summary(definition),
         truncated: truncated?
       }
       |> Map.merge(
         shape(definition, organization_id, mission_id, {kind, source_id}, events, filters)
       )}
    end
  end

  defp shape(%{value_kind: :metric} = definition, _org, _mission, _source, events, _filters) do
    samples =
      for %{at: at, payload: payload} <- events,
          value = Value.metric(definition.observable_id, payload),
          not is_nil(value),
          do: %{t: at, value: value}

    %{samples: samples, intervals: nil, not_recorded_total: nil}
  end

  defp shape(%{value_kind: :state}, org, mission, {kind, id}, events, filters) do
    in_window = events
    events = with_state_in_force(events, org, mission, kind, id, filters)

    # An event's omission counts are transitions the writer lost *before* it, after the change it
    # follows, so they belong to the interval that ends at it: that interval's state is uncertain (it
    # may have changed and changed back). The open last interval has none yet.
    intervals =
      events
      |> Enum.zip(Enum.drop(events, 1) ++ [nil])
      |> Enum.flat_map(fn {%{at: at, payload: payload}, next} ->
        case Value.state(payload) do
          nil ->
            []

          state ->
            [
              %{
                state: state,
                from: at,
                to: next && next.at,
                not_recorded: if(next, do: Value.not_recorded(next.metadata), else: 0)
              }
            ]
        end
      end)

    # The transitions the writer says it did not record before a change inside the window: the sum of
    # the intervals' counts (the state in force at the opening carries its own earlier gap, not this
    # window's).
    total = in_window |> Enum.map(&Value.not_recorded(&1.metadata)) |> Enum.sum()

    %{samples: nil, intervals: intervals, not_recorded_total: total}
  end

  # The change before the window that is still in force when it opens.
  defp with_state_in_force([], _org, _mission, _kind, _id, _filters), do: []

  defp with_state_in_force([first | _] = events, org, mission, kind, id, filters) do
    before =
      org
      |> events(mission, kind, id, observable_of(first.payload))
      |> where([e], e.occurred_at < type(^filters.from, :utc_datetime_usec))
      |> order_by([e], desc: e.occurred_at, desc: e.event_id)
      |> limit(1)
      |> select_event()
      |> Repo.all()
      |> Enum.map(&SourceTelemetry.unwrap/1)

    before ++ events
  end

  @doc false
  def events(organization_id, mission_id, kind, source_id, observable_id) do
    organization_id
    |> SourceTelemetry.scoped(mission_id)
    |> where(
      [e],
      e.subject_kind == ^kind and e.subject_id == ^source_id and
        fragment("?->'value'->>'observable_id'", e.payload_document) == ^observable_id
    )
  end

  defp select_event(query),
    do:
      select(query, [e], %{
        at: type(e.occurred_at, :utc_datetime_usec),
        payload: e.payload_document,
        metadata: e.metadata_document
      })

  defp observable_of(payload), do: payload["observable_id"]

  defp observable(observable_id) do
    case OperationalObservable.fetch(observable_id) do
      {:ok, definition} -> {:ok, definition}
      {:error, _unknown} -> {:error, :observable_not_found}
    end
  end

  defp observable_summary(definition) do
    %{
      observable_id: definition.observable_id,
      name: definition.name,
      unit: definition.unit,
      value_kind: Atom.to_string(definition.value_kind),
      value_type: Atom.to_string(definition.value_type)
    }
  end

  defp page_size(nil), do: @default_limit
  defp page_size(limit) when is_integer(limit), do: limit |> max(1) |> min(@max_limit)
end
