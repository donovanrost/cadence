defmodule Cadence.Workspace.SourceTelemetry do
  @moduledoc """
  Telemetry whose source is not a spacecraft (#698): a transport today. It is Cadence's own **operational observables**
  (`Dashboards.OperationalObservable`): `operational_events` rows of kind
  `operational_observable_metric_sampled` (a value over time) or `operational_observable_state_changed`
  (a state over time), whose `subject_kind` and `subject_id` are the source.

  **Scoped in SQL, never after a limit.** Every query is `organization_id` AND `mission_id` AND the
  source's `subject_kind` / `subject_id` (and `replay_run_id IS NULL`: these are the live platform's
  events). The older `OperationalEvents` projections read a mission-wide batch and filter by source
  afterwards, so a quiet source could read empty behind a busy one. A source the mission's own
  stores don't know is `{:error, :source_not_found}` (`Scope`), even if an event carried its id.

  `sources/3` lists the sources that have data in a window (keyset by `(kind, id)`), `points/4` one
  source's observables with their latest value (`DISTINCT ON observable`: one statement), and
  `History` one observable's samples or state intervals.
  """

  import Ecto.Query

  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.Workspace.DashboardDefinitions.Contracts.OperationalObservable
  alias Cadence.Workspace.SourceTelemetry.{Names, Scope, Value}

  # The scopes that have a producer today (ground, #698): a transport's `comms.transport.execution_state`
  # and `comms.transport.connection_state`. No observable has a contact subject, so a pass would read
  # as "no telemetry": it, a ground station, a link or a source endpoint joins when its observables
  # are produced; the closed list is the wire's and the scope check's.
  @kinds ~w(transport)
  @event_kinds ~w(operational_observable_metric_sampled operational_observable_state_changed)
  @default_window_s 24 * 3600
  @default_limit 50
  @max_limit 100

  @doc "The source kinds, as the wire names them."
  @spec kinds() :: [binary()]
  def kinds, do: @kinds

  @doc "The event kinds a source's data is made of."
  @spec event_kinds() :: [binary()]
  def event_kinds, do: @event_kinds

  @doc "The default window, in seconds."
  @spec default_window_s() :: pos_integer()
  def default_window_s, do: @default_window_s

  @doc """
  The sources with data in `[from, to]`, keyset-paged by `(kind, id)`. Filters: `:kind` (one of
  `kinds/0`), `:limit` (1 to #{@max_limit}, default #{@default_limit}), `:cursor`.
  Returns `{:ok, %{sources: [...], next_cursor: binary() | nil}}`.
  """
  @spec sources(binary(), binary(), map()) :: {:ok, map()} | {:error, :invalid_cursor}
  def sources(organization_id, mission_id, filters) do
    limit = page_size(filters[:limit])

    with {:ok, after_key} <- decode_cursor(filters[:cursor]) do
      rows =
        organization_id
        |> scoped(mission_id)
        |> within(filters.from, filters.to)
        |> kind_filter(filters[:kind])
        |> after_key(after_key)
        |> where([e], not is_nil(e.subject_id))
        |> group_by([e], [e.subject_kind, e.subject_id])
        |> order_by([e], asc: e.subject_kind, asc: e.subject_id)
        |> limit(^(limit + 1))
        |> select([e], %{
          kind: e.subject_kind,
          id: e.subject_id,
          observable_count:
            fragment("count(DISTINCT ?->'value'->>'observable_id')", e.payload_document),
          last_at: type(max(e.occurred_at), :utc_datetime_usec)
        })
        |> Repo.all()

      {page, more?} =
        if length(rows) > limit, do: {Enum.take(rows, limit), true}, else: {rows, false}

      names = Names.load(organization_id, mission_id, Enum.map(page, & &1.kind))

      {:ok,
       %{
         sources: Enum.map(page, &Map.put(&1, :name, Names.name(names, &1.kind, &1.id))),
         next_cursor: if(more?, do: page |> List.last() |> encode_cursor())
       }}
    end
  end

  @doc """
  One source's observables with data in the window and the latest value of each, newest first by
  name. `{:error, :source_not_found}` when the mission doesn't have the source.
  """
  @spec points(binary(), binary(), binary(), binary(), map()) ::
          {:ok, map()} | {:error, :source_not_found}
  def points(organization_id, mission_id, kind, source_id, %{from: from, to: to}) do
    with :ok <- Scope.verify(organization_id, mission_id, kind, source_id) do
      latest =
        organization_id
        |> scoped(mission_id)
        |> where([e], e.subject_kind == ^kind and e.subject_id == ^source_id)
        |> within(from, to)
        |> distinct([e], fragment("?->'value'->>'observable_id'", e.payload_document))
        |> order_by([e],
          asc: fragment("?->'value'->>'observable_id'", e.payload_document),
          desc: e.occurred_at,
          desc: e.event_id
        )
        |> select([e], %{
          kind: e.kind,
          at: type(e.occurred_at, :utc_datetime_usec),
          payload: e.payload_document,
          metadata: e.metadata_document
        })
        |> Repo.all()
        |> Enum.map(&unwrap/1)

      {:ok,
       %{
         name: Names.name(Names.load(organization_id, mission_id, [kind]), kind, source_id),
         points: latest |> Enum.flat_map(&point/1) |> Enum.sort_by(& &1.name)
       }}
    end
  end

  # One registry observable with its latest value; an observable the registry doesn't know is not
  # a point (never an invented one).
  defp point(%{kind: event_kind, at: at, payload: payload, metadata: metadata}) do
    with id when is_binary(id) <- payload["observable_id"],
         {:ok, definition} <- OperationalObservable.fetch(id) do
      [
        %{
          observable_id: id,
          name: definition.name,
          description: definition.description,
          unit: definition.unit,
          value_kind: Atom.to_string(definition.value_kind),
          value_type: Atom.to_string(definition.value_type),
          enum_values: Enum.map(definition.enum_values, &Atom.to_string/1),
          latest: Value.latest(event_kind, at, id, payload, metadata)
        }
      ]
    else
      _unknown -> []
    end
  end

  # The documents are stored wrapped (`%{"value" => document}`, `Persistence.JsonDocument`).
  @doc false
  def unwrap(%{payload: payload, metadata: metadata} = event) do
    %{
      event
      | payload: JsonDocument.unwrap_value(payload),
        metadata: JsonDocument.unwrap_value(metadata)
    }
  end

  # The kinds are literals in the SQL (a bound array can't prove the partial index's predicate,
  # `operational_events_source_subject_idx`, which names the same two kinds: a test pins both to
  # `event_kinds/0`).
  @doc false
  def scoped(organization_id, mission_id) do
    from(e in "operational_events",
      prefix: "platform",
      where:
        e.organization_id == ^organization_id and e.mission_id == ^mission_id and
          is_nil(e.replay_run_id) and
          fragment(
            "? IN ('operational_observable_metric_sampled', 'operational_observable_state_changed')",
            e.kind
          ) and e.subject_kind in ^@kinds
    )
  end

  @doc false
  def within(query, from, to) do
    where(
      query,
      [e],
      e.occurred_at >= type(^from, :utc_datetime_usec) and
        e.occurred_at <= type(^to, :utc_datetime_usec)
    )
  end

  defp kind_filter(query, nil), do: query
  defp kind_filter(query, kind), do: where(query, [e], e.subject_kind == ^kind)

  defp after_key(query, nil), do: query

  defp after_key(query, {kind, id}) do
    where(query, [e], e.subject_kind > ^kind or (e.subject_kind == ^kind and e.subject_id > ^id))
  end

  defp page_size(nil), do: @default_limit
  defp page_size(limit) when is_integer(limit), do: limit |> max(1) |> min(@max_limit)

  defp encode_cursor(%{kind: kind, id: id}),
    do: Base.url_encode64("#{kind}|#{id}", padding: false)

  defp decode_cursor(nil), do: {:ok, nil}

  defp decode_cursor(cursor) when is_binary(cursor) do
    with {:ok, decoded} <- Base.url_decode64(cursor, padding: false),
         [kind, id] when id != "" <- String.split(decoded, "|", parts: 2),
         true <- kind in @kinds do
      {:ok, {kind, id}}
    else
      _bad -> {:error, :invalid_cursor}
    end
  end
end
