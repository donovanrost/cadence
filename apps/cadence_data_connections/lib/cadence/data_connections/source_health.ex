defmodule Cadence.DataConnections.SourceHealth do
  @moduledoc """
  Data-plane source-health observation journal and live source-status store.

  Data owns source health (DEC-ORCH-6.5): probes and ingestion record it here, and Reads only
  projects it. It records the concrete source identity used by readers and publishes committed
  health facts on `Cadence.DataConnections.SourceState.Contracts.Facts` without knowing which products
  consume them.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.DataConnections.SourceHealth.Contracts.{SourceHealthEvent, SourceHealthStatus}
  alias Cadence.DataConnections.SourceState.Contracts.Facts

  alias Cadence.Flight.DataSources.DataSource

  alias Cadence.DataConnections.SourceState.Contracts.SourceStateEvents
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event, as: OperationalEvent

  alias Cadence.DataConnections.SourceHealth.{EventRow, StatusRow}
  alias Cadence.Platform.Repo

  @type record_result ::
          {:ok, SourceHealthEvent.t(), SourceHealthStatus.t()}
          | {:ok, :unchanged, SourceHealthStatus.t()}
          | {:error, term()}

  @type freshness :: :fresh | :stale | :missing

  @type classification :: %{
          freshness: freshness(),
          source_health: SourceHealthEvent.source_health(),
          reason: atom() | binary(),
          observed_at: DateTime.t() | nil,
          last_seen_at: DateTime.t() | nil,
          age_ms: integer() | nil,
          max_age_ms: integer() | nil,
          raw_source_health: SourceHealthEvent.source_health() | nil,
          raw_reason: atom() | binary() | nil,
          status: SourceHealthStatus.t() | nil
        }

  @default_max_age_ms 86_400_000
  # Health a dashboard READ recorded (ExecutionMonitoring: a timeout, a recovery) only says how
  # that read went. It stays fresh for minutes, not a day (qa/api-ops 11-14: one slow read left a
  # 24 h setup blocker on Now, and every later save warned). Probes and connection tests keep the
  # long window. Policy key :read_derived_max_age_ms overrides it.
  @default_read_derived_max_age_ms 600_000

  @doc "Fetches one exact event in the mission, including organization-neutral events."
  def fetch_source_health_event(organization_id, mission_id, event_id) do
    EventRow
    |> where(
      [row],
      (is_nil(row.organization_id) or row.organization_id == ^organization_id) and
        row.mission_id == ^mission_id and row.source_health_event_id == ^event_id
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :source_health_event_not_found}
      row -> {:ok, EventRow.to_domain(row)}
    end
  end

  @spec record_source_health(map(), keyword()) :: record_result()
  def record_source_health(attrs, opts \\ []) when is_map(attrs) and is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, EventBus)
    seed = SourceHealthEvent.new(attrs)

    Repo.transaction(fn ->
      current_row = Repo.get(StatusRow, seed.source_health_key)
      current_status = current_row && StatusRow.to_domain(current_row)

      record_or_touch(attrs, seed, current_row, current_status, opts)
    end)
    |> case do
      {:ok, {:changed, event, status}} ->
        maybe_publish_fact(event_bus, event, opts)
        {:ok, event, status}

      {:ok, {:unchanged, status}} ->
        {:ok, :unchanged, status}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Records a source's health observation when health events are enabled. A resolve that carries a
  registry snapshot (`DataSourceRegistry.with_snapshot/3`, #1058) first looks at the status the
  snapshot read: unchanged and observed within the touch interval, it is already recorded, so the
  call costs no query; otherwise it records as `record_source_health/2` does (a transition writes
  an event, an unchanged one is touched at most once per interval).
  """
  @spec maybe_record_source_health(map(), keyword()) :: :ok | {:error, term()}
  def maybe_record_source_health(attrs, opts \\ []) when is_map(attrs) and is_list(opts) do
    if enabled?(opts) and not recorded_in_snapshot?(attrs, opts) do
      case record_source_health(attrs, opts) do
        {:ok, :unchanged, _status} -> :ok
        {:ok, _event, _status} -> :ok
        {:error, reason} -> {:error, reason}
      end
    else
      :ok
    end
  end

  @spec list_source_health_events(binary() | nil, binary() | nil, keyword()) :: [
          SourceHealthEvent.t()
        ]
  def list_source_health_events(organization_id, mission_id, opts \\ []) when is_list(opts) do
    limit = Keyword.get(opts, :limit, 100)

    EventRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> maybe_filter_in(:source_health_key, Keyword.get(opts, :source_health_keys))
    |> maybe_filter(:logical_source, Keyword.get(opts, :logical_source))
    |> maybe_filter(:data_source_id, Keyword.get(opts, :data_source_id))
    |> maybe_filter(:source_binding_id, Keyword.get(opts, :source_binding_id))
    |> maybe_filter(:realm, Keyword.get(opts, :realm))
    |> maybe_filter(:replay_run_id, Keyword.get(opts, :replay_run_id))
    |> maybe_filter(:dataset, Keyword.get(opts, :dataset))
    |> maybe_filter(:source_health, Keyword.get(opts, :source_health))
    |> maybe_from_observed_at(Keyword.get(opts, :from_observed_at))
    |> maybe_to_observed_at(Keyword.get(opts, :to_observed_at))
    |> order_source_health_events(Keyword.get(opts, :order, :desc))
    |> limit(^limit)
    |> offset(^Keyword.get(opts, :offset, 0))
    |> Repo.all()
    |> Enum.map(&EventRow.to_domain/1)
  end

  @spec list_source_health_statuses(binary() | nil, binary() | nil, keyword()) :: [
          SourceHealthStatus.t()
        ]
  def list_source_health_statuses(organization_id, mission_id, opts \\ []) when is_list(opts) do
    StatusRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> maybe_filter_in(:source_health_key, Keyword.get(opts, :source_health_keys))
    |> maybe_filter(:logical_source, Keyword.get(opts, :logical_source))
    |> maybe_filter(:data_source_id, Keyword.get(opts, :data_source_id))
    |> maybe_filter(:source_binding_id, Keyword.get(opts, :source_binding_id))
    |> maybe_filter(:realm, Keyword.get(opts, :realm))
    |> maybe_filter(:replay_run_id, Keyword.get(opts, :replay_run_id))
    |> maybe_filter(:dataset, Keyword.get(opts, :dataset))
    |> maybe_filter(:source_health, Keyword.get(opts, :source_health))
    |> order_by([row],
      asc: row.logical_source,
      asc: row.data_source_id,
      asc: row.realm,
      asc: row.source_health_key
    )
    |> inventory_limit(Keyword.get(opts, :limit))
    |> offset(^Keyword.get(opts, :offset, 0))
    |> Repo.all()
    |> Enum.map(&StatusRow.to_domain/1)
  end

  @spec fetch_source_health_status(binary()) ::
          {:ok, SourceHealthStatus.t()} | {:error, :source_health_status_not_found}
  def fetch_source_health_status(source_health_key) when is_binary(source_health_key) do
    case Repo.get(StatusRow, source_health_key) do
      nil -> {:error, :source_health_status_not_found}
      row -> {:ok, StatusRow.to_domain(row)}
    end
  end

  @spec fetch_status_for_identity(map()) ::
          {:ok, SourceHealthStatus.t()} | {:error, :source_health_status_not_found}
  def fetch_status_for_identity(identity) when is_map(identity) do
    exact_key = SourceHealthEvent.source_health_key(identity)

    source_key =
      identity
      |> Map.merge(%{source_binding_id: nil, realm: nil, replay_run_id: nil, dataset: nil})
      |> SourceHealthEvent.source_health_key()

    # One statement for both keys, the exact one preferred (#1058; it was a read, then a second).
    rows =
      StatusRow
      |> where([row], row.source_health_key in ^Enum.uniq([exact_key, source_key]))
      |> Repo.all()

    case Enum.find(rows, &(&1.source_health_key == exact_key)) ||
           Enum.find(rows, &(&1.source_health_key == source_key)) do
      nil -> {:error, :source_health_status_not_found}
      row -> {:ok, StatusRow.to_domain(row)}
    end
  end

  @spec enabled?(keyword()) :: boolean()
  def enabled?(opts \\ []) when is_list(opts) do
    case Keyword.fetch(opts, :source_health_events?) do
      {:ok, enabled?} -> enabled?
      :error -> data_source_health_events_enabled?()
    end
  end

  @spec classify_status(SourceHealthStatus.t() | nil, DataSource.t() | nil, keyword()) ::
          classification()
  def classify_status(status, data_source \\ nil, opts \\ [])

  def classify_status(nil, data_source, opts) when is_list(opts) do
    %{
      freshness: :missing,
      source_health: :unknown,
      reason: :source_health_missing,
      observed_at: nil,
      last_seen_at: nil,
      age_ms: nil,
      max_age_ms: max_age_ms(data_source, opts),
      raw_source_health: nil,
      raw_reason: nil,
      status: nil
    }
  end

  def classify_status(%SourceHealthStatus{} = status, data_source, opts) when is_list(opts) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0) |> DateTime.truncate(:microsecond)
    last_seen_at = status.last_seen_at || status.observed_at
    age_ms = last_seen_at && DateTime.diff(now, last_seen_at, :millisecond)
    max_age_ms = status_max_age_ms(status, data_source, opts)

    if stale?(age_ms, max_age_ms) do
      %{
        freshness: :stale,
        source_health: :unknown,
        reason: :source_health_stale,
        observed_at: status.observed_at,
        last_seen_at: last_seen_at,
        age_ms: age_ms,
        max_age_ms: max_age_ms,
        raw_source_health: status.source_health,
        raw_reason: status.reason,
        status: status
      }
    else
      %{
        freshness: :fresh,
        source_health: status.source_health,
        reason: status.reason,
        observed_at: status.observed_at,
        last_seen_at: last_seen_at,
        age_ms: age_ms,
        max_age_ms: max_age_ms,
        raw_source_health: status.source_health,
        raw_reason: status.reason,
        status: status
      }
    end
  end

  defp same_health?(%SourceHealthStatus{} = status, %SourceHealthEvent{} = event),
    do: status.source_health == event.source_health

  defp same_health?(_status, _event), do: false

  # Nothing changed and it was seen a moment ago: a read that re-observes a source on every request
  # writes nothing (#1058). Unchanged but older: touched. Changed: a transition event.
  defp record_or_touch(attrs, seed, current_row, current_status, opts) do
    cond do
      same_health?(current_status, seed) and fresh?(current_status, seed, opts) ->
        {:unchanged, current_status}

      same_health?(current_status, seed) ->
        touch_status!(current_row, seed)

      true ->
        record_transition!(attrs, seed, current_status)
    end
  end

  # Seen within the touch interval, so a touch would only move `last_seen_at` a little.
  @default_touch_interval_ms 15_000

  defp fresh?(%SourceHealthStatus{} = status, %SourceHealthEvent{} = event, opts) do
    case status.last_seen_at || status.observed_at do
      %DateTime{} = last ->
        now = event.observed_at || DateTime.utc_now()
        DateTime.diff(now, last, :millisecond) < touch_interval_ms(opts)

      _never ->
        false
    end
  end

  defp fresh?(_status, _event, _opts), do: false

  defp touch_interval_ms(opts) do
    Keyword.get_lazy(opts, :health_touch_interval_ms, fn ->
      :cadence_data_connections
      |> Application.get_env(:data_source_health_touch_interval_ms, @default_touch_interval_ms)
    end)
  end

  defp recorded_in_snapshot?(attrs, opts) do
    with %{health_statuses: statuses} <- Keyword.get(opts, :registry_snapshot),
         seed = SourceHealthEvent.new(attrs),
         %SourceHealthStatus{} = status <-
           Enum.find(statuses, &(&1.source_health_key == seed.source_health_key)) do
      same_health?(status, seed) and fresh?(status, seed, opts)
    else
      _no_snapshot_or_status -> false
    end
  end

  defp touch_status!(%StatusRow{} = row, %SourceHealthEvent{} = event) do
    case Repo.update(StatusRow.touch_changeset(row, event.observed_at, event.payload)) do
      {:ok, row} ->
        {:unchanged, StatusRow.to_domain(row)}

      {:error, %Changeset{} = changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp record_transition!(attrs, %SourceHealthEvent{} = seed, current_status) do
    previous_source_health = current_status && current_status.source_health

    event =
      attrs
      |> Map.merge(%{
        source_health_key: seed.source_health_key,
        previous_source_health: previous_source_health
      })
      |> SourceHealthEvent.new()

    with {:ok, event_row} <- Repo.insert(EventRow.changeset(event)),
         source_health_event <- EventRow.to_domain(event_row),
         {:ok, %OperationalEvent{}} <-
           persist_source_health_operational_event(source_health_event),
         {:ok, status_row} <-
           source_health_event
           |> SourceHealthStatus.from_event(next_transition_count(current_status))
           |> StatusRow.changeset()
           |> Repo.insert(
             on_conflict: {:replace, StatusRow.upsert_fields()},
             conflict_target: :source_health_key
           ) do
      {:changed, source_health_event, StatusRow.to_domain(status_row)}
    else
      {:error, %Changeset{} = changeset} -> Repo.rollback(changeset)
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp persist_source_health_operational_event(%SourceHealthEvent{} = event) do
    event
    |> SourceStateEvents.from_source_health_event()
    |> then(&OperationalEvents.persist_event(Repo, &1))
  end

  defp next_transition_count(nil), do: 1
  defp next_transition_count(%SourceHealthStatus{transition_count: count}), do: count + 1

  defp maybe_publish_fact(event_bus, %SourceHealthEvent{} = event, opts) do
    if Keyword.get(opts, :publish_facts?, Keyword.get(opts, :invalidate_runtime_cache?, true)) do
      Facts.publish(event_bus, event)
    end

    :ok
  end

  defp maybe_scope_organization(query, nil), do: query

  defp maybe_scope_organization(query, organization_id) when is_binary(organization_id) do
    where(query, [row], is_nil(row.organization_id) or row.organization_id == ^organization_id)
  end

  defp maybe_scope_mission(query, nil), do: query

  defp maybe_scope_mission(query, mission_id) when is_binary(mission_id) do
    where(query, [row], row.mission_id == ^mission_id)
  end

  defp maybe_filter(query, _field, nil), do: query

  defp maybe_filter(query, field, value) do
    value = enum_string(value)
    where(query, [row], field(row, ^field) == ^value)
  end

  defp maybe_filter_in(query, _field, nil), do: query
  defp maybe_filter_in(query, _field, []), do: where(query, [_row], false)

  defp maybe_filter_in(query, field, values) when is_list(values) do
    values = Enum.map(values, &enum_string/1)
    where(query, [row], field(row, ^field) in ^values)
  end

  defp maybe_from_observed_at(query, nil), do: query

  defp maybe_from_observed_at(query, %DateTime{} = from_observed_at) do
    where(query, [row], row.observed_at >= ^from_observed_at)
  end

  defp maybe_to_observed_at(query, nil), do: query

  defp maybe_to_observed_at(query, %DateTime{} = to_observed_at) do
    where(query, [row], row.observed_at < ^to_observed_at)
  end

  defp order_source_health_events(query, order) when order in [:asc, "asc"] do
    order_by(query, [row],
      asc: row.observed_at,
      asc: row.inserted_at,
      asc: row.source_health_event_id
    )
  end

  defp order_source_health_events(query, _order) do
    order_by(query, [row],
      desc: row.observed_at,
      desc: row.inserted_at,
      desc: row.source_health_event_id
    )
  end

  defp enum_string(value) when is_atom(value), do: Atom.to_string(value)
  defp enum_string(value), do: value

  defp get_attr(%_{} = attrs, key) when is_atom(key) do
    attrs
    |> Map.from_struct()
    |> get_attr(key)
  end

  defp get_attr(attrs, key) when is_map(attrs) and is_atom(key) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))
  end

  defp get_attr(attrs, key) when is_list(attrs) and is_atom(key) do
    attrs
    |> Map.new()
    |> get_attr(key)
  end

  defp get_attr(_attrs, _key), do: nil

  defp data_source_health_events_enabled? do
    :cadence_data_connections
    |> Application.get_env(:data_source_health_events, [])
    |> Keyword.get(:enabled?, true)
  end

  defp stale?(age_ms, max_age_ms)
       when is_integer(age_ms) and is_integer(max_age_ms) and max_age_ms >= 0 do
    age_ms > max_age_ms
  end

  defp stale?(_age_ms, _max_age_ms), do: false

  defp status_max_age_ms(%SourceHealthStatus{} = status, data_source, opts) do
    max_age_ms = max_age_ms(data_source, opts)

    if read_derived?(status) do
      read_max_age_ms =
        first_integer([
          get_attr(source_health_freshness_policy(opts), :read_derived_max_age_ms),
          @default_read_derived_max_age_ms
        ])

      min(max_age_ms, read_max_age_ms)
    else
      max_age_ms
    end
  end

  # ExecutionMonitoring's payload (a dashboard read's outcome) carries the frame count and the
  # circuit; a probe's or a connection test's doesn't.
  @doc false
  def read_derived?(%SourceHealthStatus{payload: %{} = payload}),
    do:
      Enum.any?(
        [:returned_frame_count, "returned_frame_count", :circuit, "circuit"],
        &Map.has_key?(payload, &1)
      )

  def read_derived?(_status), do: false

  defp max_age_ms(data_source, opts) do
    policy = source_health_freshness_policy(opts)
    kind = data_source && normalize_policy_key(data_source.kind)
    storage = data_source && normalize_policy_key(metadata_value(data_source.metadata, :storage))

    first_integer([
      get_nested_attr(policy, [kind, storage]),
      get_nested_attr(policy, [kind, :default_max_age_ms]),
      get_attr(policy, :default_max_age_ms),
      @default_max_age_ms
    ])
  end

  defp source_health_freshness_policy(opts) do
    case Keyword.fetch(opts, :source_health_freshness) do
      {:ok, policy} ->
        policy

      :error ->
        :cadence_data_connections
        |> Application.get_env(:data_source_health_events, [])
        |> Keyword.get(:freshness, [])
    end
  end

  defp get_nested_attr(_attrs, [nil | _rest]), do: nil
  defp get_nested_attr(attrs, [key]), do: get_attr(attrs, key)

  defp get_nested_attr(attrs, [key | rest]) do
    attrs
    |> get_attr(key)
    |> get_nested_attr(rest)
  end

  defp first_integer(values) do
    Enum.find_value(values, fn
      value when is_integer(value) and value >= 0 -> value
      _other -> nil
    end)
  end

  defp metadata_value(metadata, key) when is_map(metadata) do
    Map.get(metadata, key, Map.get(metadata, Atom.to_string(key)))
  end

  defp metadata_value(_metadata, _key), do: nil

  defp normalize_policy_key(nil), do: nil
  defp normalize_policy_key(value) when is_atom(value), do: value

  defp normalize_policy_key(value) when is_binary(value) do
    String.to_existing_atom(value)
  rescue
    ArgumentError -> nil
  end

  defp normalize_policy_key(_value), do: nil
  defp inventory_limit(query, nil), do: query

  defp inventory_limit(query, count) when is_integer(count) and count > 0,
    do: limit(query, ^count)
end
