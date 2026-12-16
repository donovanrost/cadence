defmodule Cadence.Telemetry.Limits do
  @moduledoc """
  Evaluates governed limits over canonical telemetry and derived telemetry
  samples.
  """

  import Ecto.Query

  alias Cadence.Telemetry.Alarms.Ground, as: AlarmGround
  alias Ecto.Changeset
  alias Ecto.Multi

  alias Cadence.Platform.Jobs

  alias Cadence.Telemetry.Limits.Contracts.{Definition, DefinitionLifecycleEvent, Event}

  alias Cadence.Telemetry.Limits.{
    DefinitionLifecycle,
    Definitions,
    GovernedLimitDefinitionRow,
    LimitDefinitionLifecycleEventRow,
    Run,
    TelemetryLimitEvaluationRunRow
  }

  alias Cadence.Telemetry.Limits.Contracts.Facts

  alias Cadence.Platform.EventBus
  alias Cadence.Telemetry.DerivedTelemetry.Store, as: DerivedTelemetryStore
  alias Cadence.Telemetry.Limits.Store
  alias Cadence.Telemetry.Semantics.Contracts.ThresholdLimits

  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Storage.SampleRecords

  @type evaluation_mode :: :canonical_event | :latest_value_projection

  @spec persist_limit_definition(Definition.t()) :: {:ok, Definition.t()} | {:error, term()}
  def persist_limit_definition(%Definition{} = definition) do
    persist_limit_definition(definition, event_bus: EventBus)
  end

  @spec persist_limit_definition(Definition.t(), keyword()) ::
          {:ok, Definition.t()} | {:error, term()}
  def persist_limit_definition(%Definition{} = definition, opts) when is_list(opts) do
    Definitions.persist(definition, opts)
  end

  defdelegate append_limit_definition(org, mission, attrs, review, opts \\ []),
    to: Definitions,
    as: :append

  defdelegate limit_definition_review(org, mission, point, set, opts \\ []),
    to: Definitions,
    as: :review

  defdelegate limit_definitions_page(org, mission, opts \\ []), to: Definitions, as: :page

  defdelegate limit_definition_id(point, set), to: Definitions, as: :definition_id

  defdelegate limit_definition_history(org, mission, id, page), to: Definitions, as: :history

  @doc "The mission's live (active) limit definitions (#77's limit_definition kind)."
  def active_limit_definitions(org, mission),
    do: DefinitionLifecycle.list_active_definitions(org, mission, [])

  @doc """
  The ids of the points with an active limit definition: the active statuses only, without
  loading each definition (`active_limit_definitions/2` reads every definition's document).
  """
  @spec active_limit_point_ids(binary(), binary()) :: [binary()]
  def active_limit_point_ids(org, mission) do
    org
    |> DefinitionLifecycle.list_active_statuses(mission, [])
    |> Enum.map(& &1.point_id)
    |> Enum.uniq()
  end

  @doc """
  Retires a definition's limits (#77): evaluation stops, its versions stay. `publish_facts?:
  false` defers the announcement (a change set announces after its commit).
  """
  def retire_limit_definition(org, mission, %Definition{} = definition, opts \\ []),
    do:
      DefinitionLifecycle.record_definition_retirement(
        %{definition | mission_id: mission},
        Keyword.put(opts, :organization_id, org)
      )

  @doc """
  Announces the current lifecycle of these definitions (their latest event's facts), after a
  change set that changed them has committed. Previews and discarded change sets never get here.
  """
  def announce_limit_definitions(org, mission, definitions) do
    for %Definition{} = definition <- definitions do
      key =
        %{definition | mission_id: mission}
        |> DefinitionLifecycleEvent.attrs_from_definition(organization_id: org)
        |> DefinitionLifecycleEvent.definition_activation_key()

      case DefinitionLifecycle.fetch_latest_definition_lifecycle_event(org, mission, key) do
        {:ok, event} -> Facts.publish(EventBus, event)
        {:error, _none} -> :ok
      end
    end

    :ok
  end

  @doc """
  Each limit definition's latest version, leaving out one whose latest version was retired (#481):
  retiring keeps the versions, so "limits configured" (fleet, counts, the action queue) counted
  retired definitions. A definition appended again after retirement is listed with its new
  version; one with no lifecycle record (before #77) is listed as before.
  """
  @spec list_limit_definitions(binary()) :: [Definition.t()]
  def list_limit_definitions(mission_id) when is_binary(mission_id) do
    retired = retired_versions(mission_id)

    GovernedLimitDefinitionRow
    |> where([row], row.mission_id == ^mission_id)
    |> order_by([row], asc: row.limit_definition_id, desc: row.version)
    |> Repo.all()
    |> Enum.reduce(%{}, fn row, acc ->
      Map.put_new(acc, row.limit_definition_id, row)
    end)
    |> Map.values()
    |> Enum.reject(&MapSet.member?(retired, {&1.limit_definition_id, &1.version}))
    |> Enum.map(&GovernedLimitDefinitionRow.to_domain/1)
    |> Enum.sort_by(& &1.point_id)
  end

  # The definition versions whose most recent lifecycle event is a retirement.
  defp retired_versions(mission_id) do
    LimitDefinitionLifecycleEventRow
    |> where([event], event.mission_id == ^mission_id)
    |> order_by([event],
      asc: event.observed_at,
      asc: event.inserted_at,
      asc: event.limit_definition_lifecycle_event_id
    )
    |> select(
      [event],
      {event.limit_definition_id, event.limit_definition_version, event.event_type}
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn {id, version, type}, acc -> Map.put(acc, {id, version}, type) end)
    |> Enum.flat_map(fn
      {key, "retired"} -> [key]
      _active -> []
    end)
    |> MapSet.new()
  end

  @spec fetch_limit_definition(
          binary() | nil,
          binary(),
          binary(),
          pos_integer(),
          keyword()
        ) ::
          {:ok, Definition.t()} | {:error, :limit_definition_not_found}
  def fetch_limit_definition(
        organization_id,
        mission_id,
        limit_definition_id,
        version,
        opts \\ []
      )
      when (is_nil(organization_id) or is_binary(organization_id)) and is_binary(mission_id) and
             is_binary(limit_definition_id) and is_integer(version) and version > 0 and
             is_list(opts) do
    GovernedLimitDefinitionRow
    |> where(
      [row],
      row.mission_id == ^mission_id and row.limit_definition_id == ^limit_definition_id and
        row.version == ^version
    )
    |> scope_limit_definition_organization(organization_id, opts)
    |> Repo.one()
    |> limit_definition_result()
  end

  @doc """
  The definitions for `{limit_definition_id, version}` pairs, in ONE query, keyed by the pair
  (a pair with no definition is absent).
  """
  @spec fetch_limit_definitions(binary() | nil, binary(), [{binary(), pos_integer()}]) ::
          %{{binary(), pos_integer()} => Definition.t()}
  def fetch_limit_definitions(_organization_id, _mission_id, []), do: %{}

  def fetch_limit_definitions(organization_id, mission_id, keys) when is_list(keys) do
    keys = Enum.uniq(keys)
    wanted = MapSet.new(keys)

    GovernedLimitDefinitionRow
    |> where(
      [row],
      row.mission_id == ^mission_id and
        row.limit_definition_id in ^Enum.map(keys, &elem(&1, 0)) and
        row.version in ^Enum.map(keys, &elem(&1, 1))
    )
    |> scope_limit_definition_organization(organization_id, [])
    |> Repo.all()
    |> Enum.filter(&MapSet.member?(wanted, {&1.limit_definition_id, &1.version}))
    |> Map.new(&{{&1.limit_definition_id, &1.version}, GovernedLimitDefinitionRow.to_domain(&1)})
  end

  @spec fetch_latest_limit_definition(binary() | nil, binary(), binary(), keyword()) ::
          {:ok, Definition.t()} | {:error, :limit_definition_not_found}
  def fetch_latest_limit_definition(
        organization_id,
        mission_id,
        limit_definition_id,
        opts \\ []
      )
      when (is_nil(organization_id) or is_binary(organization_id)) and is_binary(mission_id) and
             is_binary(limit_definition_id) and is_list(opts) do
    GovernedLimitDefinitionRow
    |> where(
      [row],
      row.mission_id == ^mission_id and row.limit_definition_id == ^limit_definition_id
    )
    |> scope_limit_definition_organization(organization_id, opts)
    |> order_by([row], desc: row.version)
    |> limit(1)
    |> Repo.one()
    |> limit_definition_result()
  end

  @spec list_limit_definition_versions(
          binary() | nil,
          binary(),
          [{binary(), pos_integer()}]
        ) :: [Definition.t()]
  def list_limit_definition_versions(_organization_id, _mission_id, []), do: []

  def list_limit_definition_versions(organization_id, mission_id, identities)
      when (is_nil(organization_id) or is_binary(organization_id)) and is_binary(mission_id) and
             is_list(identities) do
    identity_set = MapSet.new(identities)
    limit_definition_ids = Enum.map(identities, &elem(&1, 0))
    versions = Enum.map(identities, &elem(&1, 1))

    GovernedLimitDefinitionRow
    |> where(
      [row],
      row.mission_id == ^mission_id and row.limit_definition_id in ^limit_definition_ids and
        row.version in ^versions
    )
    |> scope_limit_definition_organization(organization_id, [])
    |> Repo.all()
    |> Enum.map(&GovernedLimitDefinitionRow.to_domain/1)
    |> Enum.filter(fn definition ->
      MapSet.member?(identity_set, {definition.limit_definition_id, definition.version})
    end)
  end

  @spec fetch_limit_event(binary(), binary(), binary()) ::
          {:ok, Event.t()} | {:error, :limit_event_not_found}
  def fetch_limit_event(organization_id, mission_id, limit_event_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(limit_event_id) do
    case Store.fetch_event(organization_id, mission_id, limit_event_id) do
      {:ok, event} -> {:ok, event}
      {:error, :not_found} -> {:error, :limit_event_not_found}
    end
  end

  @spec list_limit_events_for_sample(binary(), binary(), binary(), keyword()) :: [Event.t()]
  def list_limit_events_for_sample(organization_id, mission_id, sample_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(sample_id) and
             is_list(opts) do
    source_sample_type = Keyword.get(opts, :source_sample_type)
    query_limit = Keyword.get(opts, :limit, 100)

    Store.list_events(mission_id,
      organization_id: organization_id,
      sample_id: sample_id,
      source_sample_type: source_sample_type,
      order: :desc,
      limit: query_limit
    )
  end

  @doc "A mission's limit events (`opts`: organization, point, sample, spacecraft, window, order, limit)."
  @spec list_limit_events(binary(), keyword()) :: [Event.t()]
  def list_limit_events(mission_id, opts \\ []), do: Store.list_events(mission_id, opts)

  @doc "A mission's latest evaluated limit states (`opts`: organization, points, spacecraft, order, limit)."
  @spec list_latest_limit_states(binary(), keyword()) :: [Event.t()]
  def list_latest_limit_states(mission_id, opts \\ []),
    do: Store.list_latest_states(mission_id, opts)

  @doc "Replaces a mission's latest evaluated limit states (all, or one spacecraft's) with `events`."
  @spec replace_latest_limit_states(binary(), [Event.t()], keyword()) :: :ok | {:error, term()}
  def replace_latest_limit_states(mission_id, events, opts \\ []),
    do: Store.replace_latest_states(mission_id, events, opts)

  @doc "One limit definition lifecycle event by id."
  @spec fetch_definition_lifecycle_event(binary() | nil, binary(), binary(), keyword()) ::
          {:ok, DefinitionLifecycleEvent.t()}
          | {:error, :limit_definition_lifecycle_event_not_found}
  def fetch_definition_lifecycle_event(organization_id, mission_id, event_id, opts \\ []),
    do:
      DefinitionLifecycle.fetch_definition_lifecycle_event(
        organization_id,
        mission_id,
        event_id,
        opts
      )

  @doc "The newest lifecycle event of one definition activation."
  @spec fetch_latest_definition_lifecycle_event(binary() | nil, binary(), binary(), keyword()) ::
          {:ok, DefinitionLifecycleEvent.t()}
          | {:error, :limit_definition_lifecycle_event_not_found}
  def fetch_latest_definition_lifecycle_event(
        organization_id,
        mission_id,
        activation_key,
        opts \\ []
      ),
      do:
        DefinitionLifecycle.fetch_latest_definition_lifecycle_event(
          organization_id,
          mission_id,
          activation_key,
          opts
        )

  @spec evaluate(binary(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def evaluate(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    opts = Keyword.put_new(opts, :event_bus, EventBus)
    run = build_run(mission_id, opts)

    with {:ok, persisted_run} <- insert_run(run) do
      execute_run(persisted_run, opts)
    end
  end

  @spec start_evaluate(binary(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def start_evaluate(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    run = build_run(mission_id, opts)

    with {:ok, %Run{} = persisted_run} <- insert_run(run) do
      case Jobs.enqueue(
             :telemetry_limit_evaluation,
             mission_id,
             persisted_run.limit_run_id,
             Map.merge(
               %{"limit_run_id" => persisted_run.limit_run_id},
               definition_facts(active_limit_definitions(mission_id))
             )
           ) do
        {:ok, _job} ->
          {:ok, persisted_run}

        {:error, reason} ->
          failed_run =
            %Run{
              persisted_run
              | status: :failed,
                failure_reason: {:job_enqueue_failed, reason},
                completed_at: DateTime.utc_now()
            }

          _ = update_run(failed_run)
          {:error, reason}
      end
    end
  end

  @spec fetch_run(binary()) :: {:ok, Run.t()} | {:error, term()}
  def fetch_run(limit_run_id) when is_binary(limit_run_id) do
    case Repo.get(TelemetryLimitEvaluationRunRow, limit_run_id) do
      nil ->
        {:error, :limit_run_not_found}

      %TelemetryLimitEvaluationRunRow{} = run_row ->
        {:ok, TelemetryLimitEvaluationRunRow.to_domain(run_row)}
    end
  end

  @doc false
  @spec execute_enqueued_run(binary(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def execute_enqueued_run(limit_run_id, opts \\ [])
      when is_binary(limit_run_id) and is_list(opts) do
    opts = Keyword.put_new(opts, :event_bus, EventBus)

    with {:ok, %Run{} = run} <- fetch_run(limit_run_id) do
      execute_run(run, Keyword.merge(opts_from_run(run), opts))
    end
  end

  # Facts the job carries for its words when its outcome is unknown (ux U54): the checked point
  # when there's exactly one definition, else how many (the run evaluates the active ones).
  defp definition_facts([%Definition{point_id: point_id}]) when is_binary(point_id),
    do: %{"definition_name" => point_id}

  defp definition_facts(definitions), do: %{"definition_count" => length(definitions)}

  defp build_run(mission_id, opts) do
    Run.new(%{
      mission_id: mission_id,
      metadata: %{"spacecraft_id" => Keyword.get(opts, :spacecraft_id)}
    })
  end

  defp execute_run(%Run{} = run, opts) do
    spacecraft_id = Keyword.get(opts, :spacecraft_id)
    definitions = active_limit_definitions(run.mission_id)

    with {:ok, source_samples} <- fetch_source_samples(run.mission_id, spacecraft_id),
         {:ok, limit_events} <- evaluate_samples(source_samples, definitions) do
      completed_run =
        %Run{
          run
          | status: :completed,
            evaluated_sample_count: length(source_samples),
            emitted_event_count: length(limit_events),
            definition_count: length(definitions),
            completed_at: DateTime.utc_now()
        }

      persist_completed_run(completed_run, limit_events, Keyword.fetch!(opts, :event_bus))
    else
      {:error, reason} ->
        failed_run =
          %Run{
            run
            | status: :failed,
              failure_reason: reason,
              completed_at: DateTime.utc_now()
          }

        _ = update_run(failed_run)
        {:error, reason}
    end
  end

  defp fetch_source_samples(mission_id, spacecraft_id) do
    telemetry_samples =
      mission_id
      |> SampleRecords.list_samples(spacecraft_id: spacecraft_id)
      |> Enum.map(fn sample ->
        %{
          source_sample_type: :telemetry_sample,
          sample_id: sample.sample_id,
          mission_id: sample.mission_id,
          spacecraft_id: sample.spacecraft_id,
          point_id: sample.point_id,
          point_name: sample.point_name,
          value: sample.engineering_value,
          generation_time: sample.generation_time,
          receipt_time: sample.receipt_time,
          provenance: sample.provenance
        }
      end)

    derived_samples =
      mission_id
      |> DerivedTelemetryStore.list_samples(spacecraft_id: spacecraft_id)
      |> Enum.map(fn sample ->
        %{
          source_sample_type: :derived_telemetry_sample,
          sample_id: sample.derived_sample_id,
          mission_id: sample.mission_id,
          spacecraft_id: sample.spacecraft_id,
          point_id: sample.point_id,
          point_name: sample.point_name,
          value: sample.value,
          generation_time: sample.generation_time,
          receipt_time: sample.receipt_time,
          provenance: sample.provenance
        }
      end)

    merged_samples =
      (telemetry_samples ++ derived_samples)
      |> Enum.sort(fn left, right ->
        compare_source_sample_order(left, right) != :gt
      end)

    {:ok, merged_samples}
  end

  defp evaluate_samples(source_samples, definitions) do
    evaluate_source_samples(source_samples, definitions)
  end

  @doc false
  @spec evaluate_source_samples([map()], [Definition.t()], keyword()) ::
          {:ok, [Event.t()]} | {:error, term()}
  def evaluate_source_samples(source_samples, definitions, opts \\ [])
      when is_list(source_samples) and is_list(definitions) and is_list(opts) do
    mode = Keyword.get(opts, :mode, :canonical_event)
    definitions_by_point = Enum.group_by(definitions, & &1.point_id)

    Enum.reduce_while(source_samples, {:ok, []}, fn source_sample, {:ok, acc} ->
      relevant_definitions = Map.get(definitions_by_point, source_sample.point_id, [])

      case build_events_for_sample(source_sample, relevant_definitions, mode) do
        {:ok, events} -> {:cont, {:ok, Enum.reverse(events) ++ acc}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, limit_events} -> {:ok, Enum.reverse(limit_events)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp build_events_for_sample(_source_sample, [], _mode), do: {:ok, []}

  defp build_events_for_sample(source_sample, definitions, mode) do
    Enum.reduce_while(definitions, {:ok, []}, fn %Definition{} = definition, {:ok, acc} ->
      limit_state = ThresholdLimits.limit_state(source_sample.value, definition.thresholds)

      event =
        %Event{
          limit_event_id: build_limit_event_id(definition, source_sample, mode),
          mission_id: source_sample.mission_id,
          spacecraft_id: source_sample.spacecraft_id,
          point_id: source_sample.point_id,
          point_name: source_sample.point_name,
          source_sample_type: source_sample.source_sample_type,
          sample_id: source_sample.sample_id,
          limit_definition_id: definition.limit_definition_id,
          limit_definition_version: definition.version,
          limit_set_name: definition.limit_set_name,
          evaluated_value: source_sample.value,
          limit_state: limit_state,
          normalized_state: ThresholdLimits.normalize_state(limit_state),
          violation: ThresholdLimits.violation?(limit_state),
          generation_time: source_sample.generation_time,
          receipt_time: source_sample.receipt_time,
          provenance: build_event_provenance(source_sample, definition, mode)
        }

      {:cont, {:ok, [event | acc]}}
    end)
  end

  defp persist_completed_run(%Run{} = run, limit_events, event_bus) do
    Multi.new()
    |> Multi.run(:limit_run, fn repo, _changes ->
      repo_run_update(repo, run)
    end)
    |> add_event_inserts(limit_events)
    |> Multi.run(:latest_limit_states, fn repo, _changes ->
      persist_latest_states(repo, limit_events)
    end)
    |> Multi.run(:alarm_episodes, fn repo, _changes ->
      AlarmGround.observe(repo, run.mission_id, limit_events)
    end)
    |> Repo.transaction()
    |> case do
      {:ok, changes} ->
        Enum.each(limit_events, &Facts.publish(event_bus, &1))
        AlarmGround.notify(changes.alarm_episodes)
        {:ok, run}

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  defp add_event_inserts(%Multi{} = multi, limit_events) do
    Store.add_event_inserts(multi, limit_events)
  end

  defp persist_latest_states(repo, limit_events) do
    Store.persist_latest_states(repo, limit_events)
  end

  defp compare_source_sample_order(left, right) do
    compare_source_sample_keys(source_sample_order_key(left), source_sample_order_key(right))
  end

  defp source_sample_order_key(sample) do
    {sample.receipt_time, sample.generation_time || sample.receipt_time, sample.sample_id}
  end

  defp compare_source_sample_keys(
         {receipt_a, generation_a, id_a},
         {receipt_b, generation_b, id_b}
       ) do
    case DateTime.compare(receipt_a, receipt_b) do
      :eq ->
        case DateTime.compare(generation_a, generation_b) do
          :eq -> compare_source_sample_ids(id_a, id_b)
          other -> other
        end

      other ->
        other
    end
  end

  defp compare_source_sample_ids(left, right) when left > right, do: :gt
  defp compare_source_sample_ids(left, right) when left < right, do: :lt
  defp compare_source_sample_ids(_left, _right), do: :eq

  defp build_limit_event_id(definition, source_sample, :canonical_event) do
    "limit_event:" <>
      definition.limit_definition_id <>
      ":v" <>
      Integer.to_string(definition.version) <>
      ":" <>
      Atom.to_string(source_sample.source_sample_type) <>
      ":" <> source_sample.sample_id
  end

  defp build_limit_event_id(definition, source_sample, :latest_value_projection) do
    "limit_state_snapshot:" <>
      definition.limit_definition_id <>
      ":v" <>
      Integer.to_string(definition.version) <>
      ":" <>
      Atom.to_string(source_sample.source_sample_type) <>
      ":" <> source_sample.sample_id
  end

  defp build_event_provenance(source_sample, definition, mode) do
    source_sample.provenance
    |> Map.merge(%{
      "limit_definition_id" => definition.limit_definition_id,
      "limit_definition_version" => definition.version
    })
    |> maybe_put_lifecycle_metadata(definition)
    |> maybe_put_evaluation_mode(mode)
  end

  defp maybe_put_lifecycle_metadata(provenance, %Definition{metadata: metadata})
       when is_map(metadata) do
    provenance
    |> maybe_put_metadata(metadata, "definition_activation_key")
    |> maybe_put_metadata(metadata, "limit_definition_lifecycle_event_id")
    |> maybe_put_metadata(metadata, "limit_activation_event_id")
    |> maybe_put_metadata(metadata, "limit_activation_event_type")
    |> maybe_put_metadata(metadata, "active_from")
  end

  defp maybe_put_lifecycle_metadata(provenance, %Definition{}), do: provenance

  defp maybe_put_metadata(provenance, metadata, key) do
    case Map.get(metadata, key) do
      nil -> provenance
      value -> Map.put(provenance, key, value)
    end
  end

  defp maybe_put_evaluation_mode(provenance, :latest_value_projection) do
    Map.put(provenance, "evaluation_mode", "latest_value_projection")
  end

  defp maybe_put_evaluation_mode(provenance, _mode), do: provenance

  defp active_limit_definitions(mission_id) do
    case DefinitionLifecycle.list_active_definitions(mission_id) do
      [] -> list_limit_definitions(mission_id)
      definitions -> definitions
    end
  end

  defp scope_limit_definition_organization(query, nil, _opts), do: query

  defp scope_limit_definition_organization(query, organization_id, opts) do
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

  defp limit_definition_result(nil), do: {:error, :limit_definition_not_found}

  defp limit_definition_result(%GovernedLimitDefinitionRow{} = row) do
    {:ok, GovernedLimitDefinitionRow.to_domain(row)}
  end

  defp insert_run(%Run{} = run) do
    case Repo.insert(TelemetryLimitEvaluationRunRow.changeset(run)) do
      {:ok, %TelemetryLimitEvaluationRunRow{} = run_row} ->
        {:ok, TelemetryLimitEvaluationRunRow.to_domain(run_row)}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp update_run(%Run{} = run) do
    case repo_run_update(Repo, run) do
      {:ok, %TelemetryLimitEvaluationRunRow{} = run_row} ->
        {:ok, TelemetryLimitEvaluationRunRow.to_domain(run_row)}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp repo_run_update(repo, %Run{} = run) do
    case repo.get(TelemetryLimitEvaluationRunRow, run.limit_run_id) do
      nil ->
        {:error, :limit_run_not_found}

      %TelemetryLimitEvaluationRunRow{} = run_row ->
        repo.update(TelemetryLimitEvaluationRunRow.changeset(run_row, run))
    end
  end

  defp opts_from_run(%Run{metadata: metadata}) when is_map(metadata) do
    case Map.get(metadata, "spacecraft_id", Map.get(metadata, :spacecraft_id)) do
      nil -> []
      spacecraft_id -> [spacecraft_id: spacecraft_id]
    end
  end
end
