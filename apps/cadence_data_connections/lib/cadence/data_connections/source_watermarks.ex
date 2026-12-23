defmodule Cadence.DataConnections.SourceWatermarks do
  @moduledoc """
  Data-plane source-watermark observation journal and live source-status store.

  This owner records observed ingestion progress and publishes facts consumed by read models on
  `Cadence.DataConnections.SourceState.Contracts.Facts`, the topic it shares with source health.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.DataConnections.SourceWatermarks.Contracts.{
    SourceWatermarkEvent,
    SourceWatermarkStatus
  }

  alias Cadence.DataConnections.SourceState.Contracts.SourceStateEvents
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event, as: OperationalEvent

  alias Cadence.DataConnections.SourceState.Contracts.Facts
  alias Cadence.DataConnections.SourceWatermarks.{EventRow, StatusRow, WatermarkCoalescer}
  alias Cadence.Platform.Repo

  @type record_result ::
          {:ok, SourceWatermarkEvent.t(), SourceWatermarkStatus.t()}
          | {:ok, :unchanged, SourceWatermarkStatus.t()}
          | {:error, term()}

  @doc "Fetches one exact event in the mission, including organization-neutral events."
  def fetch_source_watermark_event(organization_id, mission_id, event_id) do
    EventRow
    |> where(
      [row],
      (is_nil(row.organization_id) or row.organization_id == ^organization_id) and
        row.mission_id == ^mission_id and row.source_watermark_event_id == ^event_id
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :source_watermark_event_not_found}
      row -> {:ok, EventRow.to_domain(row)}
    end
  end

  @spec record_source_watermark(map(), keyword()) :: record_result()
  def record_source_watermark(attrs, opts \\ []) when is_map(attrs) and is_list(opts) do
    case record_source_watermarks([attrs], opts) do
      {:ok, [result]} -> result
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Records an ingestion batch atomically and publishes its facts only after commit."
  def record_source_watermarks(attributes, opts \\ [])
      when is_list(attributes) and is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, EventBus)

    entries =
      attributes
      |> Enum.map(&{&1, SourceWatermarkEvent.new(&1)})
      |> Enum.sort_by(fn {_, seed} -> seed.source_watermark_key end)

    Repo.transaction(fn ->
      Enum.map(entries, &record_watermark_entry/1)
    end)
    |> case do
      {:ok, results} ->
        {:ok,
         Enum.map(results, fn
           {:changed, event, status} ->
             maybe_publish_fact(event_bus, event, opts)
             {:ok, event, status}

           {:unchanged, status} ->
             {:ok, :unchanged, status}
         end)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp record_watermark_entry({attrs, seed}) do
    current_row = Repo.get(StatusRow, seed.source_watermark_key)
    current_status = current_row && StatusRow.to_domain(current_row)

    if same_watermark?(current_status, seed),
      do: touch_status!(current_row, seed),
      else: record_transition!(attrs, seed, current_status)
  end

  @spec list_source_watermark_events(binary() | nil, binary() | nil, keyword()) :: [
          SourceWatermarkEvent.t()
        ]
  def list_source_watermark_events(organization_id, mission_id, opts \\ []) when is_list(opts) do
    limit = Keyword.get(opts, :limit, 100)

    EventRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> maybe_filter(:logical_source, Keyword.get(opts, :logical_source))
    |> maybe_filter(:data_source_id, Keyword.get(opts, :data_source_id))
    |> maybe_filter(:source_binding_id, Keyword.get(opts, :source_binding_id))
    |> maybe_filter(:realm, Keyword.get(opts, :realm))
    |> maybe_filter(:replay_run_id, Keyword.get(opts, :replay_run_id))
    |> maybe_filter(:dataset, Keyword.get(opts, :dataset))
    |> maybe_from_observed_at(Keyword.get(opts, :from_observed_at))
    |> maybe_to_observed_at(Keyword.get(opts, :to_observed_at))
    |> order_by([row],
      desc: row.observed_at,
      desc: row.inserted_at,
      desc: row.source_watermark_event_id
    )
    |> limit(^limit)
    |> offset(^Keyword.get(opts, :offset, 0))
    |> Repo.all()
    |> Enum.map(&EventRow.to_domain/1)
  end

  @spec list_source_watermark_statuses(binary() | nil, binary() | nil, keyword()) :: [
          SourceWatermarkStatus.t()
        ]
  def list_source_watermark_statuses(organization_id, mission_id, opts \\ [])
      when is_list(opts) do
    StatusRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> maybe_filter(:logical_source, Keyword.get(opts, :logical_source))
    |> maybe_filter(:data_source_id, Keyword.get(opts, :data_source_id))
    |> maybe_filter(:source_binding_id, Keyword.get(opts, :source_binding_id))
    |> maybe_filter(:realm, Keyword.get(opts, :realm))
    |> maybe_filter(:replay_run_id, Keyword.get(opts, :replay_run_id))
    |> maybe_filter(:dataset, Keyword.get(opts, :dataset))
    |> order_by([row],
      asc: row.logical_source,
      asc: row.data_source_id,
      asc: row.realm,
      asc: row.source_watermark_key
    )
    |> inventory_limit(Keyword.get(opts, :limit))
    |> offset(^Keyword.get(opts, :offset, 0))
    |> Repo.all()
    |> Enum.map(&StatusRow.to_domain/1)
  end

  @doc """
  When data last arrived per data source in a mission: the newest `latest_receipt_time` of its
  status rows, as `%{data_source_id => DateTime.t()}` (sources that never received are absent).

  A read, not a write: the coalescer's pending window is overlaid in memory on the stored rows,
  the way a flush would have replaced them (a row's pending window replaces its stored value),
  so the answer is what a flush-then-read gives without the transaction.
  """
  @spec latest_receipts_by_source(binary() | nil, binary()) :: %{binary() => DateTime.t()}
  def latest_receipts_by_source(organization_id, mission_id) when is_binary(mission_id) do
    stored =
      StatusRow
      |> maybe_scope_organization(organization_id)
      |> maybe_scope_mission(mission_id)
      |> select([row], {row.source_watermark_key, row.data_source_id, row.latest_receipt_time})
      |> Repo.all()
      |> Map.new(fn {key, source, at} -> {key, {source, at}} end)

    mission_id
    |> WatermarkCoalescer.pending()
    |> Enum.filter(fn {_key, attrs} ->
      is_nil(organization_id) or attrs.organization_id in [nil, organization_id]
    end)
    |> Enum.reduce(stored, fn {key, attrs}, rows ->
      Map.update(
        rows,
        key,
        {attrs.data_source_id, attrs.latest_receipt_time},
        fn {source, _at} -> {source, attrs.latest_receipt_time} end
      )
    end)
    |> Map.values()
    |> Enum.reject(fn {_source, at} -> is_nil(at) end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {source, times} -> {source, Enum.max(times, DateTime)} end)
  end

  @spec fetch_source_watermark_status(binary()) ::
          {:ok, SourceWatermarkStatus.t()} | {:error, :source_watermark_status_not_found}
  def fetch_source_watermark_status(source_watermark_key) when is_binary(source_watermark_key) do
    case Repo.get(StatusRow, source_watermark_key) do
      nil -> {:error, :source_watermark_status_not_found}
      row -> {:ok, StatusRow.to_domain(row)}
    end
  end

  @spec fetch_status_for_identity(map()) ::
          {:ok, SourceWatermarkStatus.t()} | {:error, :source_watermark_status_not_found}
  def fetch_status_for_identity(identity) when is_map(identity) do
    exact_key = SourceWatermarkEvent.source_watermark_key(identity)

    source_key =
      identity
      |> Map.merge(%{source_binding_id: nil, realm: nil, replay_run_id: nil, dataset: nil})
      |> SourceWatermarkEvent.source_watermark_key()

    # One statement for both keys, the exact one preferred (#1058; it was a read, then a second).
    rows =
      StatusRow
      |> where([row], row.source_watermark_key in ^Enum.uniq([exact_key, source_key]))
      |> Repo.all()

    case Enum.find(rows, &(&1.source_watermark_key == exact_key)) ||
           Enum.find(rows, &(&1.source_watermark_key == source_key)) do
      nil -> {:error, :source_watermark_status_not_found}
      row -> {:ok, StatusRow.to_domain(row)}
    end
  end

  @doc """
  Merges observed attributes into the coalescer's pending window (#690): in memory, written in
  bulk later, so there is no database work here and no row shared between paths.
  """
  @spec observe_many([map()], keyword()) :: :ok
  def observe_many(attributes, opts) when is_list(attributes) and is_list(opts) do
    Enum.each(attributes, &WatermarkCoalescer.observe(&1, opts))
  end

  @doc """
  Writes the pending source-watermark window of a mission (the end-of-pass flush of #690): the
  entry point for callers outside Data, so the coalescer's own module stays internal.
  """
  @spec flush_mission(binary() | nil) :: :ok | {:error, term()}
  def flush_mission(mission_id), do: WatermarkCoalescer.flush_mission(mission_id)

  @doc "Writes the pending source-watermark window of one status row."
  @spec flush_key(binary()) :: :ok | {:error, term()}
  def flush_key(source_watermark_key), do: WatermarkCoalescer.flush_key(source_watermark_key)

  @spec enabled?(keyword()) :: boolean()
  def enabled?(opts \\ []) when is_list(opts) do
    case Keyword.fetch(opts, :source_watermark_events?) do
      {:ok, enabled?} -> enabled?
      :error -> data_source_watermark_events_enabled?()
    end
  end

  defp same_watermark?(%SourceWatermarkStatus{} = status, %SourceWatermarkEvent{} = event) do
    status.complete_through == event.complete_through and
      status.latest_receipt_time == event.latest_receipt_time and
      effective_retention_starts_at(status, event) == status.retention_starts_at and
      status.sample_count == event.sample_count and
      status.confidence == event.confidence
  end

  defp same_watermark?(_status, _event), do: false

  defp touch_status!(%StatusRow{} = row, %SourceWatermarkEvent{} = event) do
    case Repo.update(
           StatusRow.touch_changeset(
             row,
             event.observed_at,
             event.payload
           )
         ) do
      {:ok, row} ->
        {:unchanged, StatusRow.to_domain(row)}

      {:error, %Changeset{} = changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp record_transition!(attrs, %SourceWatermarkEvent{} = seed, current_status) do
    event =
      attrs
      |> Map.merge(previous_attrs(current_status))
      |> Map.put(:event_type, event_type(seed, current_status))
      |> Map.put(:retention_starts_at, effective_retention_starts_at(current_status, seed))
      |> SourceWatermarkEvent.new()

    with {:ok, event_row} <- Repo.insert(EventRow.changeset(event)),
         source_watermark_event <- EventRow.to_domain(event_row),
         {:ok, %OperationalEvent{}} <-
           persist_source_watermark_operational_event(source_watermark_event),
         {:ok, status_row} <-
           source_watermark_event
           |> SourceWatermarkStatus.from_event(next_transition_count(current_status))
           |> StatusRow.changeset()
           |> Repo.insert(
             on_conflict: {:replace, StatusRow.upsert_fields()},
             conflict_target: :source_watermark_key
           ) do
      {:changed, source_watermark_event, StatusRow.to_domain(status_row)}
    else
      {:error, %Changeset{} = changeset} -> Repo.rollback(changeset)
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp persist_source_watermark_operational_event(%SourceWatermarkEvent{} = event) do
    event
    |> SourceStateEvents.from_source_watermark_event()
    |> then(&OperationalEvents.persist_event(Repo, &1))
  end

  defp previous_attrs(nil), do: %{}

  defp previous_attrs(%SourceWatermarkStatus{} = status) do
    %{
      previous_complete_through: status.complete_through,
      previous_latest_receipt_time: status.latest_receipt_time,
      previous_retention_starts_at: status.retention_starts_at
    }
  end

  defp event_type(%SourceWatermarkEvent{}, nil), do: :observed

  defp event_type(%SourceWatermarkEvent{} = event, %SourceWatermarkStatus{} = previous) do
    cond do
      retreated?(event.complete_through, previous.complete_through) or
          retreated?(event.latest_receipt_time, previous.latest_receipt_time) ->
        :retreated

      advanced?(event.complete_through, previous.complete_through) or
          advanced?(event.latest_receipt_time, previous.latest_receipt_time) ->
        :advanced

      true ->
        :changed
    end
  end

  defp advanced?(%DateTime{} = left, %DateTime{} = right),
    do: DateTime.compare(left, right) == :gt

  defp advanced?(%DateTime{}, nil), do: true
  defp advanced?(_left, _right), do: false

  defp retreated?(%DateTime{} = left, %DateTime{} = right),
    do: DateTime.compare(left, right) == :lt

  defp retreated?(nil, %DateTime{}), do: true
  defp retreated?(_left, _right), do: false

  defp effective_retention_starts_at(nil, %SourceWatermarkEvent{} = event),
    do: event.retention_starts_at

  defp effective_retention_starts_at(
         %SourceWatermarkStatus{} = status,
         %SourceWatermarkEvent{} = event
       ) do
    earlier_datetime(status.retention_starts_at, event.retention_starts_at)
  end

  defp earlier_datetime(nil, datetime), do: datetime
  defp earlier_datetime(datetime, nil), do: datetime

  defp earlier_datetime(%DateTime{} = left, %DateTime{} = right) do
    if DateTime.compare(left, right) == :gt, do: right, else: left
  end

  defp next_transition_count(nil), do: 1
  defp next_transition_count(%SourceWatermarkStatus{transition_count: count}), do: count + 1

  defp maybe_publish_fact(event_bus, %SourceWatermarkEvent{} = event, opts) do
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

  defp maybe_from_observed_at(query, nil), do: query

  defp maybe_from_observed_at(query, %DateTime{} = from_observed_at) do
    where(query, [row], row.observed_at >= ^from_observed_at)
  end

  defp maybe_to_observed_at(query, nil), do: query

  defp maybe_to_observed_at(query, %DateTime{} = to_observed_at) do
    where(query, [row], row.observed_at < ^to_observed_at)
  end

  defp enum_string(value) when is_atom(value), do: Atom.to_string(value)
  defp enum_string(value), do: value

  defp data_source_watermark_events_enabled? do
    :cadence_data_connections
    |> Application.get_env(:data_source_watermark_events, [])
    |> Keyword.get(:enabled?, true)
  end

  defp inventory_limit(query, nil), do: query

  defp inventory_limit(query, count) when is_integer(count) and count > 0,
    do: limit(query, ^count)
end
