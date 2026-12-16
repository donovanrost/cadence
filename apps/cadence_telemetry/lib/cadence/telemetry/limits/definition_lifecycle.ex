defmodule Cadence.Telemetry.Limits.DefinitionLifecycle do
  @moduledoc """
  Durable lifecycle log and active projection for governed limit definitions.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Telemetry.Limits.{
    ActiveDefinition,
    ActiveLimitDefinitionRow,
    DefinitionLock,
    GovernedLimitDefinitionRow,
    LimitDefinitionLifecycleEventRow
  }

  alias Cadence.Telemetry.Limits.Contracts.{Definition, DefinitionLifecycleEvent, Facts}

  alias Cadence.Platform.EventBus
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event, as: OperationalEvent
  alias Cadence.Telemetry.Limits.Contracts.OperationalEvents, as: LimitEvents

  alias Cadence.Platform.Repo

  @type record_result ::
          {:ok, DefinitionLifecycleEvent.t(), ActiveDefinition.t()}
          | {:ok, :unchanged, ActiveDefinition.t()}
          | {:error, term()}

  def history_page(org, mission, point, set, requested) do
    query =
      from(row in LimitDefinitionLifecycleEventRow,
        where:
          row.organization_id == ^org and row.mission_id == ^mission and
            row.point_id == ^point and row.limit_set_name == ^set
      )

    total = Repo.aggregate(query, :count)
    page = max(1, min(requested, max(1, ceil(total / 25))))

    items =
      query
      |> order_by([row], desc: row.observed_at, desc: row.limit_definition_lifecycle_event_id)
      |> limit(25)
      |> offset(^((page - 1) * 25))
      |> Repo.all()
      |> Enum.map(&LimitDefinitionLifecycleEventRow.to_domain/1)

    %{items: items, total_count: total, page: page}
  end

  @spec record_definition_activation(Definition.t(), map() | struct(), keyword()) ::
          record_result()
  def record_definition_activation(%Definition{} = definition, persisted_row, opts \\ [])
      when is_list(opts) do
    opts = Keyword.put_new(opts, :event_bus, EventBus)

    attrs =
      definition
      |> DefinitionLifecycleEvent.attrs_from_definition(
        Keyword.merge(opts,
          organization_id: get_attr(persisted_row, :organization_id),
          payload: payload_from_definition(definition, persisted_row, opts)
        )
      )

    seed = DefinitionLifecycleEvent.new(attrs)

    DefinitionLock.run(
      seed.organization_id,
      seed.mission_id,
      seed.point_id,
      seed.limit_set_name,
      fn ->
        current_row = Repo.get(ActiveLimitDefinitionRow, seed.definition_activation_key)
        current_status = current_row && ActiveLimitDefinitionRow.to_domain(current_row)

        if same_definition?(current_status, seed) do
          touch_status!(current_row, seed)
        else
          record_transition!(attrs, seed, current_status)
        end
      end
    )
    |> case do
      {:ok, {:changed, event, status}} ->
        maybe_publish_limit_definition(event, opts)
        {:ok, event, status}

      {:ok, {:unchanged, status}} ->
        {:ok, :unchanged, status}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Retires a definition's active limits (#77): a `retired` lifecycle event (and its
  `limit_definition_retired` operational event) and the active projection row removed, so
  evaluation stops reading it; the definition's versions stay. Facts are published only when
  `publish_facts?` (a change set publishes after its commit). `{:ok, event}` or
  `{:error, :active_limit_definition_not_found}`.
  """
  def record_definition_retirement(%Definition{} = definition, opts \\ []) when is_list(opts) do
    opts = Keyword.put_new(opts, :event_bus, EventBus)
    now = DateTime.utc_now()

    attrs =
      DefinitionLifecycleEvent.attrs_from_definition(
        definition,
        Keyword.merge(opts, event_type: :retired, reason: :definition_retired, active_to: now)
      )

    seed = DefinitionLifecycleEvent.new(attrs)

    DefinitionLock.run(
      seed.organization_id,
      seed.mission_id,
      seed.point_id,
      seed.limit_set_name,
      fn ->
        case Repo.get(ActiveLimitDefinitionRow, seed.definition_activation_key) do
          nil -> Repo.rollback(:active_limit_definition_not_found)
          row -> retire!(attrs, row)
        end
      end
    )
    |> case do
      {:ok, event} ->
        maybe_publish_limit_definition(event, opts)
        {:ok, event}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp retire!(attrs, %ActiveLimitDefinitionRow{} = row) do
    event =
      attrs
      |> Map.merge(previous_attrs(ActiveLimitDefinitionRow.to_domain(row)))
      |> DefinitionLifecycleEvent.new()

    with {:ok, event_row} <- Repo.insert(LimitDefinitionLifecycleEventRow.changeset(event)),
         lifecycle_event = LimitDefinitionLifecycleEventRow.to_domain(event_row),
         {:ok, %OperationalEvent{}} <- persist_limit_definition_operational_event(lifecycle_event),
         {:ok, _deleted} <- Repo.delete(row) do
      lifecycle_event
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  @spec list_definition_lifecycle_events(binary() | nil, binary() | nil, keyword()) :: [
          DefinitionLifecycleEvent.t()
        ]
  def list_definition_lifecycle_events(organization_id, mission_id, opts \\ [])
      when is_list(opts) do
    limit = Keyword.get(opts, :limit, 100)

    LimitDefinitionLifecycleEventRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> maybe_filter(:point_id, Keyword.get(opts, :point_id))
    |> maybe_filter(:limit_set_name, Keyword.get(opts, :limit_set_name))
    |> maybe_filter(:limit_definition_id, Keyword.get(opts, :limit_definition_id))
    |> order_by([row], desc: row.observed_at, desc: row.inserted_at)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&LimitDefinitionLifecycleEventRow.to_domain/1)
  end

  @spec fetch_definition_lifecycle_event(binary() | nil, binary(), binary(), keyword()) ::
          {:ok, DefinitionLifecycleEvent.t()}
          | {:error, :limit_definition_lifecycle_event_not_found}
  def fetch_definition_lifecycle_event(
        organization_id,
        mission_id,
        lifecycle_event_id,
        opts \\ []
      )
      when (is_nil(organization_id) or is_binary(organization_id)) and is_binary(mission_id) and
             is_binary(lifecycle_event_id) and is_list(opts) do
    LimitDefinitionLifecycleEventRow
    |> where(
      [row],
      row.mission_id == ^mission_id and
        row.limit_definition_lifecycle_event_id == ^lifecycle_event_id
    )
    |> scope_lifecycle_organization(organization_id, opts)
    |> Repo.one()
    |> lifecycle_event_result()
  end

  @spec fetch_latest_definition_lifecycle_event(
          binary() | nil,
          binary(),
          binary(),
          keyword()
        ) ::
          {:ok, DefinitionLifecycleEvent.t()}
          | {:error, :limit_definition_lifecycle_event_not_found}
  def fetch_latest_definition_lifecycle_event(
        organization_id,
        mission_id,
        definition_activation_key,
        opts \\ []
      )
      when (is_nil(organization_id) or is_binary(organization_id)) and is_binary(mission_id) and
             is_binary(definition_activation_key) and is_list(opts) do
    LimitDefinitionLifecycleEventRow
    |> where(
      [row],
      row.mission_id == ^mission_id and
        row.definition_activation_key == ^definition_activation_key
    )
    |> scope_lifecycle_organization(organization_id, opts)
    |> order_by([row], desc: row.observed_at, desc: row.inserted_at)
    |> limit(1)
    |> Repo.one()
    |> lifecycle_event_result()
  end

  @spec list_active_statuses(binary() | nil, binary() | nil, keyword()) :: [
          ActiveDefinition.t()
        ]
  def list_active_statuses(organization_id, mission_id, opts \\ []) when is_list(opts) do
    ActiveLimitDefinitionRow
    |> maybe_scope_organization(organization_id)
    |> maybe_scope_mission(mission_id)
    |> maybe_filter(:point_id, Keyword.get(opts, :point_id))
    |> maybe_filter(:limit_set_name, Keyword.get(opts, :limit_set_name))
    |> maybe_filter(:scope_type, Keyword.get(opts, :scope_type))
    |> maybe_filter(:scope_ref, Keyword.get(opts, :scope_ref))
    |> maybe_filter(:realm, Keyword.get(opts, :realm))
    |> where([row], is_nil(row.active_to))
    |> order_by([row], asc: row.point_id, asc: row.limit_set_name)
    |> Repo.all()
    |> Enum.map(&ActiveLimitDefinitionRow.to_domain/1)
  end

  @spec fetch_active_status(binary()) ::
          {:ok, ActiveDefinition.t()} | {:error, :active_limit_definition_not_found}
  def fetch_active_status(definition_activation_key) when is_binary(definition_activation_key) do
    case Repo.get(ActiveLimitDefinitionRow, definition_activation_key) do
      nil -> {:error, :active_limit_definition_not_found}
      row -> {:ok, ActiveLimitDefinitionRow.to_domain(row)}
    end
  end

  @spec fetch_active_status_for_definition(Definition.t(), keyword()) ::
          {:ok, ActiveDefinition.t()} | {:error, :active_limit_definition_not_found}
  def fetch_active_status_for_definition(%Definition{} = definition, opts \\ [])
      when is_list(opts) do
    definition
    |> DefinitionLifecycleEvent.attrs_from_definition(opts)
    |> DefinitionLifecycleEvent.definition_activation_key()
    |> fetch_active_status()
  end

  @spec list_active_definitions(binary(), keyword()) :: [Definition.t()]
  def list_active_definitions(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    nil
    |> list_active_statuses(mission_id, opts)
    |> hydrate_active_definitions()
  end

  @spec list_active_definitions(binary(), binary(), keyword()) :: [Definition.t()]
  def list_active_definitions(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    organization_id
    |> list_active_statuses(mission_id, opts)
    |> hydrate_active_definitions()
  end

  defp same_definition?(%ActiveDefinition{} = status, %DefinitionLifecycleEvent{} = event) do
    status.limit_definition_id == event.limit_definition_id and
      status.limit_definition_version == event.limit_definition_version and
      status.active_to == event.active_to
  end

  defp same_definition?(_status, _event), do: false

  defp touch_status!(%ActiveLimitDefinitionRow{} = row, %DefinitionLifecycleEvent{} = event) do
    case Repo.update(
           ActiveLimitDefinitionRow.touch_changeset(row, event.observed_at, event.payload)
         ) do
      {:ok, row} ->
        {:unchanged, ActiveLimitDefinitionRow.to_domain(row)}

      {:error, %Changeset{} = changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp record_transition!(attrs, %DefinitionLifecycleEvent{}, current_status) do
    event =
      attrs
      |> Map.merge(previous_attrs(current_status))
      |> Map.put(:event_type, event_type(current_status))
      |> DefinitionLifecycleEvent.new()

    with {:ok, event_row} <- Repo.insert(LimitDefinitionLifecycleEventRow.changeset(event)),
         lifecycle_event <- LimitDefinitionLifecycleEventRow.to_domain(event_row),
         {:ok, %OperationalEvent{}} <-
           persist_limit_definition_operational_event(lifecycle_event),
         {:ok, status_row} <-
           lifecycle_event
           |> ActiveDefinition.from_event(next_transition_count(current_status))
           |> ActiveLimitDefinitionRow.changeset()
           |> Repo.insert(
             on_conflict: {:replace, ActiveLimitDefinitionRow.upsert_fields()},
             conflict_target: :definition_activation_key
           ) do
      {:changed, lifecycle_event, ActiveLimitDefinitionRow.to_domain(status_row)}
    else
      {:error, %Changeset{} = changeset} -> Repo.rollback(changeset)
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp persist_limit_definition_operational_event(%DefinitionLifecycleEvent{} = event) do
    event
    |> LimitEvents.from_limit_definition_lifecycle_event()
    |> then(&OperationalEvents.persist_event(Repo, &1))
  end

  defp previous_attrs(nil), do: %{}

  defp previous_attrs(%ActiveDefinition{} = status) do
    %{
      previous_limit_definition_id: status.limit_definition_id,
      previous_limit_definition_version: status.limit_definition_version
    }
  end

  defp event_type(nil), do: :registered
  defp event_type(%ActiveDefinition{}), do: :activated

  defp next_transition_count(nil), do: 1
  defp next_transition_count(%ActiveDefinition{transition_count: count}), do: count + 1

  defp maybe_publish_limit_definition(%DefinitionLifecycleEvent{} = event, opts) do
    if Keyword.get(opts, :publish_facts?, Keyword.get(opts, :invalidate_runtime_cache?, true)) do
      Facts.publish(Keyword.fetch!(opts, :event_bus), event)
    end

    :ok
  end

  defp hydrate_active_definitions(statuses) do
    statuses
    |> Enum.map(&hydrate_active_definition/1)
    |> Enum.reject(&is_nil/1)
  end

  defp hydrate_active_definition(%ActiveDefinition{} = status) do
    GovernedLimitDefinitionRow
    |> where(
      [row],
      row.mission_id == ^status.mission_id and
        row.limit_definition_id == ^status.limit_definition_id and
        row.version == ^status.limit_definition_version
    )
    |> maybe_scope_organization(status.organization_id)
    |> Repo.one()
    |> case do
      nil ->
        nil

      %GovernedLimitDefinitionRow{} = row ->
        row
        |> GovernedLimitDefinitionRow.to_domain()
        |> put_lifecycle_metadata(status)
    end
  end

  defp put_lifecycle_metadata(%Definition{} = definition, %ActiveDefinition{} = status) do
    lifecycle_metadata = %{
      "definition_activation_key" => status.definition_activation_key,
      "limit_definition_lifecycle_event_id" => status.limit_definition_lifecycle_event_id,
      "limit_activation_event_id" => status.limit_definition_lifecycle_event_id,
      "limit_activation_event_type" => Atom.to_string(status.event_type),
      "active_from" => DateTime.to_iso8601(status.active_from)
    }

    %Definition{definition | metadata: Map.merge(definition.metadata || %{}, lifecycle_metadata)}
  end

  defp payload_from_definition(%Definition{} = definition, persisted_row, opts) do
    %{
      source: Keyword.get(opts, :source, "governance.persist_limit_definition"),
      limit_definition_id: definition.limit_definition_id,
      limit_definition_version: definition.version,
      persisted_row_id: get_attr(persisted_row, :id)
    }
  end

  defp maybe_scope_organization(query, nil), do: query

  defp maybe_scope_organization(query, organization_id) when is_binary(organization_id) do
    where(query, [row], row.organization_id == ^organization_id)
  end

  defp scope_lifecycle_organization(query, nil, _opts), do: query

  defp scope_lifecycle_organization(query, organization_id, opts) do
    if Keyword.get(opts, :include_unscoped?, false) do
      where(
        query,
        [row],
        is_nil(row.organization_id) or row.organization_id == ^organization_id
      )
    else
      where(query, [row], row.organization_id == ^organization_id)
    end
  end

  defp lifecycle_event_result(nil),
    do: {:error, :limit_definition_lifecycle_event_not_found}

  defp lifecycle_event_result(%LimitDefinitionLifecycleEventRow{} = row) do
    {:ok, LimitDefinitionLifecycleEventRow.to_domain(row)}
  end

  defp maybe_scope_mission(query, nil), do: query

  defp maybe_scope_mission(query, mission_id) when is_binary(mission_id) do
    where(query, [row], row.mission_id == ^mission_id)
  end

  defp maybe_filter(query, _field, nil), do: query
  defp maybe_filter(query, _field, ""), do: query

  defp maybe_filter(query, field, value) when is_atom(field) do
    where(query, [row], field(row, ^field) == ^enum_string(value))
  end

  defp enum_string(value) when is_atom(value), do: Atom.to_string(value)
  defp enum_string(value), do: value

  defp get_attr(attrs, key, default \\ nil)

  defp get_attr(%_{} = attrs, key, default) when is_atom(key) do
    attrs
    |> Map.from_struct()
    |> get_attr(key, default)
  end

  defp get_attr(attrs, key, default) when is_map(attrs) and is_atom(key) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end

  defp get_attr(_attrs, _key, default), do: default
end
