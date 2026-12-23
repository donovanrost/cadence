defmodule Cadence.DataConnections.DataSources do
  @moduledoc """
  Persistence boundary for desired data-source definitions and bindings.

  Boot (`ensure_default_managed_sources!/0`) inserts a default binding only when it's missing, so a
  platform admin's switch survives a restart. The flip side: a code change to a default binding's
  fields doesn't reach an existing database at boot; it needs a migration or an explicit switch.
  """

  import Ecto.Query

  alias Cadence.Boundary.Ids
  alias Cadence.DataConnections.DataSources.Contracts.{DataSourceEvent, Facts}

  alias Cadence.Flight.DataSources.{
    DataBinding,
    DataBindingEvent,
    DataBindingInterval,
    DataSource
  }

  alias Cadence.DataConnections.DataSourceCredentials
  alias Cadence.DataConnections.DataSources.Lifecycle

  alias Cadence.DataConnections.DataSources.Store.{
    DataBindingEventRow,
    DataBindingRow,
    DataSourceEventRow,
    DataSourceRow
  }

  alias Cadence.DataConnections.DataSources.Contracts.OperationalEvents, as: BindingEvents
  alias Cadence.Platform.Audited
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.Repo
  alias Ecto.Changeset

  @default_data_source_id "managed_questdb_primary"
  @default_limits_data_source_id "managed_limits_projection"
  @default_operational_observables_data_source_id "managed_operational_observables"
  @default_events_data_source_id "managed_events_projection"
  @default_binding_id "default_flight_telemetry"
  @default_limits_binding_id "default_flight_limits"
  @default_operational_observables_binding_id "default_flight_operational_observables"
  @default_events_binding_id "default_flight_events"

  @doc "Fetches one exact event in the mission, including organization-neutral events."
  def fetch_data_binding_event(organization_id, mission_id, event_id) do
    DataBindingEventRow
    |> where(
      [row],
      (is_nil(row.organization_id) or row.organization_id == ^organization_id) and
        row.mission_id == ^mission_id and row.data_binding_event_id == ^event_id
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :data_binding_event_not_found}
      row -> {:ok, DataBindingEventRow.to_domain(row)}
    end
  end

  @spec default_managed_data_source() :: DataSource.t()
  def default_managed_data_source do
    %DataSource{
      data_source_id: @default_data_source_id,
      owner: :cadence,
      kind: :managed_tsdb,
      adapter: :telemetry,
      isolation_level: :shared,
      capabilities: %{
        range_scan?: true,
        bounded_history?: true,
        latest?: true,
        watermarks?: true,
        # The managed QuestDB source decimates natively (TelemetryReads.decimated_sample_history_result;
        # the adapter probe reports it too). Declaring false made every time-series widget, whose
        # history sampling is decimated_envelope, fail publish readiness (2026-11-13, lead/qa).
        native_decimation?: true
      },
      metadata: %{storage: :questdb, bootstrap_default?: true}
    }
  end

  @spec default_limits_data_source() :: DataSource.t()
  def default_limits_data_source do
    %DataSource{
      data_source_id: @default_limits_data_source_id,
      owner: :cadence,
      kind: :projection,
      adapter: :limits,
      isolation_level: :shared,
      capabilities: %{
        latest_state?: true,
        event_history?: true,
        definition_intervals?: true,
        watermarks?: true
      },
      metadata: %{storage: :postgres_projection, bootstrap_default?: true}
    }
  end

  @spec default_operational_observables_data_source() :: DataSource.t()
  def default_operational_observables_data_source do
    %DataSource{
      data_source_id: @default_operational_observables_data_source_id,
      owner: :cadence,
      kind: :projection,
      adapter: :operational_observables,
      isolation_level: :shared,
      capabilities: %{
        constellation_health?: true,
        watermarks?: false
      },
      metadata: %{storage: :postgres_projection, bootstrap_default?: true}
    }
  end

  @spec default_events_data_source() :: DataSource.t()
  def default_events_data_source do
    %DataSource{
      data_source_id: @default_events_data_source_id,
      owner: :cadence,
      kind: :projection,
      adapter: :events,
      isolation_level: :shared,
      capabilities: %{
        contact_intervals?: true,
        mission_timeline?: true,
        source_health_transitions?: true,
        source_watermark_events?: true,
        source_capability_postures?: true,
        telemetry_revision_decisions?: true,
        watermarks?: false
      },
      metadata: %{storage: :postgres_projection, bootstrap_default?: true}
    }
  end

  @spec default_flight_telemetry_binding() :: DataBinding.t()
  def default_flight_telemetry_binding do
    %DataBinding{
      binding_id: @default_binding_id,
      realm: :flight,
      logical_source: :telemetry,
      data_source_id: @default_data_source_id,
      dataset: "flight",
      priority: 0,
      metadata: %{bootstrap_default?: true}
    }
  end

  @spec default_flight_limits_binding() :: DataBinding.t()
  def default_flight_limits_binding do
    %DataBinding{
      binding_id: @default_limits_binding_id,
      realm: :flight,
      logical_source: :limits,
      data_source_id: @default_limits_data_source_id,
      dataset: "semantic_latest_alarm_states",
      priority: 0,
      metadata: %{bootstrap_default?: true}
    }
  end

  @spec default_flight_operational_observables_binding() :: DataBinding.t()
  def default_flight_operational_observables_binding do
    %DataBinding{
      binding_id: @default_operational_observables_binding_id,
      realm: :flight,
      logical_source: :operational_observables,
      data_source_id: @default_operational_observables_data_source_id,
      dataset: "operational_observables",
      priority: 0,
      metadata: %{bootstrap_default?: true}
    }
  end

  @spec default_flight_events_binding() :: DataBinding.t()
  def default_flight_events_binding do
    %DataBinding{
      binding_id: @default_events_binding_id,
      realm: :flight,
      logical_source: :events,
      data_source_id: @default_events_data_source_id,
      dataset: "mission_events",
      priority: 0,
      metadata: %{bootstrap_default?: true}
    }
  end

  @spec ensure_default_managed_sources!() :: %{
          data_source: DataSource.t(),
          data_binding: DataBinding.t(),
          data_sources: [DataSource.t()],
          data_bindings: [DataBinding.t()]
        }
  def ensure_default_managed_sources! do
    with {:ok, data_source} <- persist_data_source(default_managed_data_source()),
         {:ok, limits_data_source} <- persist_data_source(default_limits_data_source()),
         {:ok, operational_observables_data_source} <-
           persist_data_source(default_operational_observables_data_source()),
         {:ok, events_data_source} <- persist_data_source(default_events_data_source()),
         {:ok, data_binding} <- ensure_data_binding(default_flight_telemetry_binding()),
         {:ok, limits_data_binding} <- ensure_data_binding(default_flight_limits_binding()),
         {:ok, operational_observables_binding} <-
           ensure_data_binding(default_flight_operational_observables_binding()),
         {:ok, events_binding} <- ensure_data_binding(default_flight_events_binding()) do
      %{
        data_source: data_source,
        data_binding: data_binding,
        data_sources: [
          data_source,
          limits_data_source,
          operational_observables_data_source,
          events_data_source
        ],
        data_bindings: [
          data_binding,
          limits_data_binding,
          operational_observables_binding,
          events_binding
        ]
      }
    else
      {:error, reason} ->
        raise "failed to bootstrap data sources: #{inspect(reason)}"
    end
  end

  @doc """
  A new data source's id. It is opaque (`Cadence.Boundary.Ids.opaque/1`) and never made from the
  source's name, so it says nothing about any other organization's sources (#1292); the name a
  person gives is `metadata.display_name`. The platform-shared sources keep their fixed ids.
  """
  @spec new_data_source_id() :: binary()
  def new_data_source_id, do: Ids.opaque("data_source")

  @doc """
  Registers a new data source: `persist_data_source/2`, refused (`:data_source_exists`, in the
  same transaction) when a source already has the id, so a registration never overwrites one.
  """
  @spec register_data_source(DataSource.t(), keyword()) ::
          {:ok, DataSource.t()} | {:error, term()}
  def register_data_source(%DataSource{data_source_id: id} = data_source, opts \\ [])
      when is_binary(id) and id != "" and is_list(opts),
      do: persist_data_source(data_source, Keyword.put(opts, :register?, true))

  @spec persist_data_source(DataSource.t(), keyword()) :: {:ok, DataSource.t()} | {:error, term()}
  def persist_data_source(%DataSource{} = data_source, opts \\ []) when is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, EventBus)

    with :ok <- validate_data_source_credentials(data_source),
         {:ok, {data_source, event}} <-
           Repo.transaction(fn -> persist_data_source_projection!(data_source, opts) end) do
      if event, do: Facts.publish(event_bus, event)
      audited(event)
      {:ok, data_source}
    else
      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # A data source event is an audited record (`data`): tell the organization audit.
  defp audited(%{organization_id: organization_id, mission_id: mission_id})
       when is_binary(organization_id),
       do: Audited.publish(organization_id, "data", mission_id)

  defp audited(_no_event), do: :ok

  # Boot seeds a default binding only when it's missing. Re-persisting it at every start reverted a
  # platform admin's switch of that binding to another platform-shared source (api-ops, 11-15).
  defp ensure_data_binding(%DataBinding{binding_id: binding_id} = default) do
    case fetch_data_binding(binding_id) do
      {:ok, existing} -> {:ok, existing}
      {:error, :data_binding_not_found} -> persist_data_binding(default)
    end
  end

  @doc """
  Persists a binding and its event in one transaction, publishing the event after commit.
  `before_commit` (optional) runs inside the transaction with the persisted binding; anything but
  `:ok` rolls the write back and is returned, so evidence the write needs (such as its platform
  audit entry, #1297) commits with it or not at all.
  """
  @spec persist_data_binding(DataBinding.t(), keyword()) ::
          {:ok, DataBinding.t()} | {:error, term()}
  def persist_data_binding(%DataBinding{} = data_binding, opts \\ []) when is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, EventBus)
    before_commit = Keyword.get(opts, :before_commit, fn _binding -> :ok end)

    Repo.transaction(fn ->
      with {:ok, binding, event} <- persist_data_binding_projection(data_binding, opts),
           :ok <- before_commit.(binding) do
        {binding, event}
      else
        {:error, reason} -> Repo.rollback(reason)
        other -> Repo.rollback(other)
      end
    end)
    |> case do
      {:ok, {data_binding, event}} ->
        if event, do: Facts.publish(event_bus, event)
        {:ok, data_binding}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec fetch_data_binding(binary()) :: {:ok, DataBinding.t()} | {:error, :data_binding_not_found}
  def fetch_data_binding(binding_id) when is_binary(binding_id) do
    case Repo.get(DataBindingRow, binding_id) do
      nil -> {:error, :data_binding_not_found}
      row -> {:ok, DataBindingRow.to_domain(row)}
    end
  end

  @spec fetch_data_source(binary()) :: {:ok, DataSource.t()} | {:error, :data_source_not_found}
  def fetch_data_source(data_source_id) when is_binary(data_source_id) do
    case Repo.get(DataSourceRow, data_source_id) do
      nil -> {:error, :data_source_not_found}
      row -> {:ok, DataSourceRow.to_domain(row)}
    end
  end

  @spec disable_data_source(binary(), map(), keyword()) ::
          {:ok, DataSource.t()} | {:error, term()}
  def disable_data_source(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    mutate_data_source(data_source_id, attrs, opts, fn %DataSource{} = current, occurred_at ->
      %DataSource{current | status: :disabled, disabled_at: occurred_at}
    end)
  end

  @spec enable_data_source(binary(), map(), keyword()) :: {:ok, DataSource.t()} | {:error, term()}
  def enable_data_source(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    mutate_data_source(data_source_id, attrs, opts, fn %DataSource{} = current, _occurred_at ->
      %DataSource{current | status: :active, disabled_at: nil}
    end)
  end

  @spec reconcile_tsdb_backend(binary(), map(), keyword()) ::
          {:ok, DataSource.t()} | {:error, term()}
  def reconcile_tsdb_backend(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    Lifecycle.reconcile_tsdb_backend(
      data_source_id,
      attrs,
      opts,
      source_operation_callbacks()
    )
  end

  @spec request_tsdb_backend_deprovisioning(binary(), map(), keyword()) ::
          {:ok, DataSource.t()} | {:error, term()}
  def request_tsdb_backend_deprovisioning(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    Lifecycle.request_tsdb_backend_deprovisioning(
      data_source_id,
      attrs,
      opts,
      source_operation_callbacks()
    )
  end

  @spec request_tsdb_backend_provisioning(binary(), map(), keyword()) ::
          {:ok, DataSource.t()} | {:error, term()}
  def request_tsdb_backend_provisioning(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    Lifecycle.request_tsdb_backend_provisioning(
      data_source_id,
      attrs,
      opts,
      source_operation_callbacks()
    )
  end

  @spec complete_tsdb_backend_provisioning(binary(), map(), keyword()) ::
          {:ok, DataSource.t()} | {:error, term()}
  def complete_tsdb_backend_provisioning(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    Lifecycle.complete_tsdb_backend_provisioning(
      data_source_id,
      attrs,
      opts,
      source_operation_callbacks()
    )
  end

  @spec complete_tsdb_backend_deprovisioning(binary(), map(), keyword()) ::
          {:ok, DataSource.t()} | {:error, term()}
  def complete_tsdb_backend_deprovisioning(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    Lifecycle.complete_tsdb_backend_deprovisioning(
      data_source_id,
      attrs,
      opts,
      source_operation_callbacks()
    )
  end

  @spec disable_data_binding(binary(), map(), keyword()) ::
          {:ok, DataBinding.t()} | {:error, term()}
  def disable_data_binding(binding_id, attrs \\ %{}, opts \\ [])
      when is_binary(binding_id) and is_map(attrs) and is_list(opts) do
    mutate_data_binding(binding_id, attrs, opts, fn current, occurred_at ->
      %DataBinding{} = current

      %DataBinding{
        current
        | status: :disabled,
          disabled_at: occurred_at,
          active_to: get_attr(attrs, :active_to, current.active_to)
      }
    end)
  end

  @spec enable_data_binding(binary(), map(), keyword()) ::
          {:ok, DataBinding.t()} | {:error, term()}
  def enable_data_binding(binding_id, attrs \\ %{}, opts \\ [])
      when is_binary(binding_id) and is_map(attrs) and is_list(opts) do
    mutate_data_binding(binding_id, attrs, opts, fn current, _occurred_at ->
      %DataBinding{} = current

      %DataBinding{
        current
        | status: :active,
          disabled_at: nil,
          superseded_at: nil,
          active_from: get_attr(attrs, :active_from, current.active_from),
          active_to: get_attr(attrs, :active_to, current.active_to)
      }
    end)
  end

  @spec supersede_data_binding(binary(), map(), keyword()) ::
          {:ok, DataBinding.t()} | {:error, term()}
  def supersede_data_binding(binding_id, attrs \\ %{}, opts \\ [])
      when is_binary(binding_id) and is_map(attrs) and is_list(opts) do
    mutate_data_binding(binding_id, attrs, opts, fn current, occurred_at ->
      %DataBinding{} = current

      %DataBinding{
        current
        | status: :superseded,
          active_to: get_attr(attrs, :active_to, current.active_to || occurred_at),
          superseded_at: occurred_at
      }
    end)
  end

  @spec list_data_binding_events(binary(), keyword()) :: [DataBindingEvent.t()]
  def list_data_binding_events(binding_id, opts \\ [])
      when is_binary(binding_id) and is_list(opts) do
    limit = Keyword.get(opts, :limit, 100)

    DataBindingEventRow
    |> where([row], row.binding_id == ^binding_id)
    |> order_by([row], desc: row.occurred_at, desc: row.inserted_at)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&DataBindingEventRow.to_domain/1)
  end

  @spec list_data_source_events(binary() | nil, binary() | nil, keyword()) :: [
          DataSourceEvent.t()
        ]
  def list_data_source_events(organization_id \\ nil, mission_id \\ nil, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    DataSourceEventRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> maybe_filter_data_source_id(Keyword.get(opts, :data_source_id))
    |> order_by([row], desc: row.occurred_at, desc: row.inserted_at)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&DataSourceEventRow.to_domain/1)
  end

  @spec list_data_binding_intervals(binary() | nil, binary() | nil, keyword()) :: [
          DataBindingInterval.t()
        ]
  def list_data_binding_intervals(organization_id \\ nil, mission_id \\ nil, opts \\ []) do
    DataBindingEventRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> order_by([row], asc: row.binding_id, asc: row.occurred_at, asc: row.inserted_at)
    |> Repo.all()
    |> Enum.map(&DataBindingEventRow.to_domain/1)
    |> events_to_intervals()
    |> filter_intervals(opts)
  end

  @spec list_data_sources(binary() | nil, binary() | nil) :: [DataSource.t()]
  def list_data_sources(organization_id \\ nil, mission_id \\ nil) do
    DataSourceRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> order_by([row], asc: row.data_source_id)
    |> Repo.all()
    |> Enum.map(&DataSourceRow.to_domain/1)
  end

  @spec list_data_bindings(binary() | nil, binary() | nil) :: [DataBinding.t()]
  def list_data_bindings(organization_id \\ nil, mission_id \\ nil) do
    DataBindingRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> order_by([row], asc: row.priority, asc: row.binding_id)
    |> Repo.all()
    |> Enum.map(&DataBindingRow.to_domain/1)
  end

  @doc """
  The ids of the missions that have an active binding of their own for `logical_source` (and, when
  given, `realm`): the missions a switch of the platform binding would not move.
  """
  @spec mission_ids_with_active_binding(binary(), binary() | nil) :: [binary()]
  def mission_ids_with_active_binding(logical_source, realm)
      when is_binary(logical_source) and (is_binary(realm) or is_nil(realm)) do
    query =
      from(row in DataBindingRow,
        where:
          not is_nil(row.mission_id) and row.logical_source == ^logical_source and
            row.status == "active",
        select: row.mission_id
      )

    query
    |> then(fn query -> if realm, do: where(query, [row], row.realm == ^realm), else: query end)
    |> Repo.all()
  end

  @spec list_data_realms(binary() | nil, binary() | nil, keyword()) :: [binary()]
  def list_data_realms(organization_id \\ nil, mission_id \\ nil, opts \\ []) do
    logical_source = Keyword.get(opts, :logical_source, :telemetry)
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

    realms =
      organization_id
      |> list_data_bindings(mission_id)
      |> Enum.filter(&(&1.logical_source == logical_source and active_binding?(&1, now)))
      |> Enum.map(&normalize_realm/1)
      |> Enum.uniq()
      |> Enum.sort_by(&realm_sort_key/1)

    case realms do
      [] -> ["flight"]
      realms -> realms
    end
  end

  defp validate_data_source_credentials(%DataSource{credentials_ref: nil}), do: :ok

  # A reference is an organization's own (#1295): a source with none can't name one.
  defp validate_data_source_credentials(%DataSource{organization_id: nil}),
    do: {:error, :credential_reference_not_found}

  defp validate_data_source_credentials(%DataSource{} = data_source) do
    case DataSourceCredentials.resolve(data_source.organization_id, data_source.credentials_ref,
           organization_id: data_source.organization_id,
           mission_id: data_source.mission_id,
           data_source_id: data_source.data_source_id
         ) do
      {:ok, _resolved_credential} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp persist_data_source_projection(%DataSource{} = data_source, opts) do
    previous_row = Repo.get(DataSourceRow, data_source.data_source_id)

    if previous_row && Keyword.get(opts, :register?, false),
      do: {:error, :data_source_exists},
      else: project_data_source(previous_row, data_source, opts)
  end

  defp project_data_source(previous_row, %DataSource{} = data_source, opts) do
    previous = previous_row && DataSourceRow.to_domain(previous_row)

    if same_data_source_projection?(previous, data_source) do
      {:ok, previous, nil}
    else
      event = data_source_event(data_source, previous, opts)
      data_source = %{data_source | current_event_id: event.data_source_event_id}

      with {:ok, row} <- persist_data_source_row(previous_row, data_source),
           {:ok, event_row} <-
             event
             |> DataSourceEventRow.changeset()
             |> Repo.insert() do
        {:ok, DataSourceRow.to_domain(row), DataSourceEventRow.to_domain(event_row)}
      else
        {:error, %Changeset{} = changeset} -> {:error, changeset}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp persist_data_source_projection!(%DataSource{} = data_source, opts) do
    case persist_data_source_projection(data_source, opts) do
      {:ok, source, event} -> {source, event}
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp mutate_data_source(data_source_id, attrs, opts, update_fun) do
    occurred_at = occurred_at(attrs, opts)

    with {:ok, %DataSource{} = current} <- fetch_data_source(data_source_id) do
      current
      |> update_fun.(occurred_at)
      |> persist_data_source(Keyword.put(opts, :occurred_at, occurred_at))
    end
  end

  defp source_operation_callbacks do
    {&fetch_data_source/1, &persist_data_source/2}
  end

  defp persist_data_source_row(nil, %DataSource{} = data_source) do
    data_source
    |> DataSourceRow.changeset()
    |> Repo.insert()
  end

  defp persist_data_source_row(%DataSourceRow{} = row, %DataSource{} = data_source) do
    row
    |> DataSourceRow.changeset(data_source)
    |> Repo.update()
  end

  defp data_source_event_type(%DataSource{status: :active}, %DataSource{status: :disabled}),
    do: :enabled

  defp data_source_event_type(%DataSource{status: :disabled}, %DataSource{}), do: :disabled
  defp data_source_event_type(%DataSource{}, %DataSource{}), do: :changed
  defp data_source_event_type(%DataSource{}, nil), do: :registered

  defp current_source_event_attrs(%DataSource{} = data_source) do
    %{
      data_source_id: data_source.data_source_id,
      organization_id: data_source.organization_id,
      mission_id: data_source.mission_id,
      current_status: data_source.status,
      current_owner: data_source.owner,
      current_kind: data_source.kind,
      current_adapter: data_source.adapter,
      current_isolation_level: data_source.isolation_level,
      current_credentials_ref: data_source.credentials_ref,
      current_capabilities: data_source.capabilities,
      current_metadata: data_source.metadata
    }
  end

  defp previous_source_event_attrs(nil), do: %{}

  defp previous_source_event_attrs(%DataSource{} = previous) do
    %{
      previous_status: previous.status,
      previous_owner: previous.owner,
      previous_kind: previous.kind,
      previous_adapter: previous.adapter,
      previous_isolation_level: previous.isolation_level,
      previous_credentials_ref: previous.credentials_ref,
      previous_capabilities: previous.capabilities,
      previous_metadata: previous.metadata
    }
  end

  defp data_source_event(%DataSource{} = data_source, previous, opts) do
    data_source
    |> current_source_event_attrs()
    |> Map.merge(previous_source_event_attrs(previous))
    |> Map.merge(%{
      event_type: data_source_event_type(data_source, previous),
      actor_id: Keyword.get(opts, :actor_id),
      occurred_at: Keyword.get(opts, :occurred_at, DateTime.utc_now()),
      payload: Keyword.get(opts, :payload, %{})
    })
    |> DataSourceEvent.new()
  end

  defp same_data_source_projection?(nil, %DataSource{}), do: false

  defp same_data_source_projection?(%DataSource{} = previous, %DataSource{} = current) do
    comparable_source_attrs(previous) == comparable_source_attrs(current)
  end

  defp comparable_source_attrs(%DataSource{} = data_source) do
    %{
      data_source_id: data_source.data_source_id,
      owner: enum_string(data_source.owner),
      kind: enum_string(data_source.kind),
      adapter: enum_string(data_source.adapter),
      organization_id: data_source.organization_id,
      mission_id: data_source.mission_id,
      isolation_level: enum_string(data_source.isolation_level),
      credentials_ref: data_source.credentials_ref,
      status: enum_string(data_source.status),
      disabled_at: data_source.disabled_at,
      capabilities: JsonDocument.encode(data_source.capabilities),
      metadata: JsonDocument.encode(data_source.metadata)
    }
  end

  defp persist_data_binding_projection(%DataBinding{} = data_binding, opts) do
    previous_row = previous_binding_row(data_binding.binding_id, opts)
    previous = previous_row && DataBindingRow.to_domain(previous_row)
    data_binding = prepare_data_binding_projection(data_binding, previous)

    with :ok <- expected_source(previous, opts),
         :ok <- platform_binding_invariant(previous, data_binding) do
      persist_changed_data_binding(previous_row, previous, data_binding, opts)
    end
  end

  # A switch made against what the operator saw (`expected_data_source_id:`) locks the row and
  # refuses when someone else moved the binding since, so a stale confirmation can't overwrite it.
  defp previous_binding_row(binding_id, opts) do
    if Keyword.has_key?(opts, :expected_data_source_id) do
      DataBindingRow
      |> where([row], row.binding_id == ^binding_id)
      |> lock("FOR UPDATE")
      |> Repo.one()
    else
      Repo.get(DataBindingRow, binding_id)
    end
  end

  defp expected_source(previous, opts) do
    case Keyword.fetch(opts, :expected_data_source_id) do
      :error ->
        :ok

      {:ok, expected}
      when is_struct(previous, DataBinding) and previous.data_source_id == expected ->
        :ok

      {:ok, _stale} ->
        {:error, {:binding_changed, previous && previous.data_source_id}}
    end
  end

  # A platform-wide binding (no organization) serves every tenant that falls back to it, so it
  # stays platform-wide and only ever points at a platform-shared source (DataSource.
  # platform_shared?/1). Enforced here, at the one write path, whatever the caller: the console
  # switch, a disable/enable/supersede with attrs, a smoke task given that binding id, or boot.
  # A binding's organization never changes, in either direction: no organization takes over a
  # platform binding, and no organization's binding becomes every tenant's fallback (api-ops).
  defp platform_binding_invariant(
         %DataBinding{organization_id: before},
         %DataBinding{organization_id: now}
       )
       when before != now,
       do: {:error, :platform_binding_scope_change}

  defp platform_binding_invariant(_previous, %DataBinding{organization_id: nil} = binding) do
    case fetch_data_source(binding.data_source_id) do
      {:ok, source} ->
        if DataSource.platform_shared?(source), do: :ok, else: {:error, :platform_target_required}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp platform_binding_invariant(_previous, _binding), do: :ok

  defp persist_changed_data_binding(previous_row, previous, data_binding, opts) do
    if same_data_binding_projection?(previous, data_binding) do
      {:ok, previous, nil}
    else
      event = data_binding_event(data_binding, previous, opts)
      data_binding = %{data_binding | current_event_id: event.data_binding_event_id}

      with {:ok, row} <- persist_data_binding_row(previous_row, data_binding),
           {:ok, event_row} <-
             event
             |> DataBindingEventRow.changeset()
             |> Repo.insert(),
           event = DataBindingEventRow.to_domain(event_row),
           {:ok, _operational_event_or_skipped} <- persist_data_binding_operational_event(event) do
        {:ok, DataBindingRow.to_domain(row), event}
      else
        {:error, %Changeset{} = changeset} -> {:error, changeset}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp persist_data_binding_operational_event(%DataBindingEvent{mission_id: mission_id})
       when is_nil(mission_id) or mission_id == "",
       do: {:ok, :skipped_non_mission_scoped_binding}

  defp persist_data_binding_operational_event(%DataBindingEvent{} = event) do
    event
    |> BindingEvents.from_data_binding_event()
    |> then(&OperationalEvents.persist_event(Repo, &1))
  end

  defp prepare_data_binding_projection(%DataBinding{} = data_binding, nil) do
    %DataBinding{
      data_binding
      | binding_version: positive_integer(data_binding.binding_version, 1)
    }
  end

  defp prepare_data_binding_projection(%DataBinding{} = data_binding, %DataBinding{} = previous) do
    %DataBinding{data_binding | binding_version: previous.binding_version + 1}
  end

  defp persist_data_binding_row(nil, %DataBinding{} = data_binding) do
    data_binding
    |> DataBindingRow.changeset()
    |> Repo.insert()
  end

  defp persist_data_binding_row(%DataBindingRow{} = row, %DataBinding{} = data_binding) do
    row
    |> DataBindingRow.changeset(data_binding)
    |> Repo.update()
  end

  defp mutate_data_binding(binding_id, attrs, opts, update_fun) do
    occurred_at = occurred_at(attrs, opts)

    with {:ok, %DataBinding{} = current} <- fetch_data_binding(binding_id) do
      current
      |> update_fun.(occurred_at)
      |> apply_data_binding_attrs(attrs)
      |> persist_data_binding(Keyword.put(opts, :occurred_at, occurred_at))
    end
  end

  defp data_binding_event(%DataBinding{} = data_binding, previous, opts) do
    data_binding
    |> current_event_attrs()
    |> Map.merge(previous_event_attrs(previous))
    |> Map.merge(%{
      event_type: data_binding_event_type(data_binding, previous),
      actor_id: Keyword.get(opts, :actor_id),
      occurred_at: Keyword.get(opts, :occurred_at, DateTime.utc_now()),
      payload: Keyword.get(opts, :payload, %{})
    })
    |> DataBindingEvent.new()
  end

  defp current_event_attrs(%DataBinding{} = data_binding) do
    %{
      binding_id: data_binding.binding_id,
      organization_id: data_binding.organization_id,
      mission_id: data_binding.mission_id,
      current_status: data_binding.status,
      current_binding_version: data_binding.binding_version,
      current_logical_source: data_binding.logical_source,
      current_realm: data_binding.realm,
      current_data_source_id: data_binding.data_source_id,
      current_dataset: data_binding.dataset,
      current_priority: data_binding.priority,
      current_active_from: data_binding.active_from,
      current_active_to: data_binding.active_to
    }
  end

  defp previous_event_attrs(nil), do: %{}

  defp previous_event_attrs(%DataBinding{} = previous) do
    %{
      previous_status: previous.status,
      previous_binding_version: previous.binding_version,
      previous_logical_source: previous.logical_source,
      previous_realm: previous.realm,
      previous_data_source_id: previous.data_source_id,
      previous_dataset: previous.dataset,
      previous_priority: previous.priority,
      previous_active_from: previous.active_from,
      previous_active_to: previous.active_to
    }
  end

  defp data_binding_event_type(%DataBinding{}, nil), do: :registered

  defp data_binding_event_type(%DataBinding{status: :disabled}, %DataBinding{}), do: :disabled
  defp data_binding_event_type(%DataBinding{status: :superseded}, %DataBinding{}), do: :superseded

  defp data_binding_event_type(%DataBinding{status: :active}, %DataBinding{
         status: previous_status
       })
       when previous_status in [:disabled, :superseded],
       do: :enabled

  defp data_binding_event_type(%DataBinding{}, %DataBinding{}), do: :changed

  defp same_data_binding_projection?(nil, %DataBinding{}), do: false

  defp same_data_binding_projection?(%DataBinding{} = previous, %DataBinding{} = current) do
    comparable_binding_attrs(previous) == comparable_binding_attrs(current)
  end

  defp comparable_binding_attrs(%DataBinding{} = data_binding) do
    %{
      binding_id: data_binding.binding_id,
      organization_id: data_binding.organization_id,
      mission_id: data_binding.mission_id,
      realm: enum_string(data_binding.realm),
      logical_source: enum_string(data_binding.logical_source),
      data_source_id: data_binding.data_source_id,
      dataset: data_binding.dataset,
      priority: data_binding.priority,
      status: enum_string(data_binding.status),
      active_from: data_binding.active_from,
      active_to: data_binding.active_to,
      disabled_at: data_binding.disabled_at,
      superseded_at: data_binding.superseded_at,
      metadata: JsonDocument.encode(data_binding.metadata)
    }
  end

  defp apply_data_binding_attrs(%DataBinding{} = data_binding, attrs) do
    %DataBinding{
      data_binding
      | data_source_id: get_attr(attrs, :data_source_id, data_binding.data_source_id),
        dataset: get_attr(attrs, :dataset, data_binding.dataset),
        priority: get_attr(attrs, :priority, data_binding.priority),
        metadata: merge_metadata(data_binding.metadata, get_attr(attrs, :metadata))
    }
  end

  defp merge_metadata(metadata, nil), do: metadata

  defp merge_metadata(metadata, patch) when is_map(metadata) and is_map(patch),
    do: Map.merge(metadata, patch)

  defp merge_metadata(_metadata, patch) when is_map(patch), do: patch
  defp merge_metadata(metadata, _patch), do: metadata

  defp occurred_at(attrs, opts) do
    attrs
    |> get_attr(:occurred_at, Keyword.get(opts, :occurred_at, DateTime.utc_now()))
    |> DateTime.truncate(:microsecond)
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default

  defp enum_string(nil), do: nil
  defp enum_string(value) when is_atom(value), do: Atom.to_string(value)
  defp enum_string(value), do: value

  defp get_attr(attrs, key, default \\ nil) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end

  defp events_to_intervals(events) do
    events
    |> Enum.group_by(& &1.binding_id)
    |> Enum.flat_map(fn {_binding_id, binding_events} ->
      binding_events
      |> Enum.sort_by(&event_sort_key/1)
      |> binding_events_to_intervals()
    end)
    |> Enum.sort_by(&interval_sort_key/1)
  end

  defp binding_events_to_intervals(events) do
    events
    |> Enum.zip(tl(events) ++ [nil])
    |> Enum.map(fn {event, next_event} ->
      DataBindingInterval.from_event(event, next_event && next_event.occurred_at)
    end)
  end

  defp event_sort_key(%DataBindingEvent{} = event) do
    {DateTime.to_unix(event.occurred_at, :microsecond), event.data_binding_event_id}
  end

  defp interval_sort_key(%DataBindingInterval{} = interval) do
    {interval.binding_id, DateTime.to_unix(interval.started_at, :microsecond)}
  end

  defp filter_intervals(intervals, opts) do
    intervals
    |> maybe_filter_interval_binding_id(Keyword.get(opts, :binding_id))
    |> maybe_filter_interval_logical_source(Keyword.get(opts, :logical_source))
    |> maybe_filter_interval_realm(Keyword.get(opts, :realm))
  end

  defp maybe_filter_interval_binding_id(intervals, nil), do: intervals

  defp maybe_filter_interval_binding_id(intervals, binding_id) when is_binary(binding_id) do
    Enum.filter(intervals, &(&1.binding_id == binding_id))
  end

  defp maybe_filter_interval_logical_source(intervals, nil), do: intervals

  defp maybe_filter_interval_logical_source(intervals, logical_source) do
    Enum.filter(intervals, &(normalize_enum(&1.logical_source) == normalize_enum(logical_source)))
  end

  defp maybe_filter_interval_realm(intervals, nil), do: intervals

  defp maybe_filter_interval_realm(intervals, realm) do
    Enum.filter(intervals, &(normalize_enum(&1.realm) == normalize_enum(realm)))
  end

  defp maybe_filter_data_source_id(query, nil), do: query

  defp maybe_filter_data_source_id(query, data_source_id) when is_binary(data_source_id) do
    where(query, [row], row.data_source_id == ^data_source_id)
  end

  defp normalize_enum(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize_enum(value), do: value

  defp maybe_scope_organization(query, nil), do: query

  defp maybe_scope_organization(query, organization_id) when is_binary(organization_id) do
    where(query, [row], is_nil(row.organization_id) or row.organization_id == ^organization_id)
  end

  defp maybe_scope_mission(query, nil), do: query

  defp maybe_scope_mission(query, mission_id) when is_binary(mission_id) do
    where(query, [row], is_nil(row.mission_id) or row.mission_id == ^mission_id)
  end

  defp active_binding?(%DataBinding{} = binding, %DateTime{} = now) do
    DataBinding.active?(binding) and active_after?(binding.active_from, now) and
      active_before?(binding.active_to, now)
  end

  defp active_after?(nil, _now), do: true
  defp active_after?(active_from, now), do: DateTime.compare(active_from, now) != :gt

  defp active_before?(nil, _now), do: true
  defp active_before?(active_to, now), do: DateTime.compare(active_to, now) == :gt

  defp normalize_realm(%DataBinding{realm: realm}) when is_atom(realm), do: Atom.to_string(realm)
  defp normalize_realm(%DataBinding{realm: realm}), do: realm

  defp realm_sort_key("flight"), do: {0, "flight"}
  defp realm_sort_key("rehearsal"), do: {1, "rehearsal"}
  defp realm_sort_key("replay"), do: {2, "replay"}
  defp realm_sort_key(realm), do: {3, realm}
end
