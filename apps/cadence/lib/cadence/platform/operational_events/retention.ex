defmodule Cadence.Platform.OperationalEvents.Retention do
  @moduledoc """
  Retention for `operational_events` (#771, #694): the table the timeline, the event sentences, a
  pass's "telemetry stored" and the dashboards' event sources read, which nothing aged out.

  **By class of kind, and a kind with no class is kept.** A deletion is decided per kind by its owner,
  never defaulted, so `classes/1` names the kinds that may age out and how long; every other kind
  (config and activation, dashboards, limits, contacts, providers and credentials, source binding,
  data-management decisions: audit and timeline history) is kept until its owner sets days.
  `kept_kinds/0` names them, and a test makes the split total: a new
  `Event.Kind` can't be added without deciding.

    * `runtime` (`operational_event_runtime_days`, the observation retention): the runtime's capability,
      timer and action records (`managed_*`, `transport_*`), written at the ingest rate.
    * `watermark` (`operational_event_watermark_days`, `watermark_event_days`): the watermark
      transitions `data_source_watermark_events` already ages out (the current state is the status row).
    * `settled` (`operational_event_settled_days`, 90): `source_watermark_settled`, one per contact:
      **a pass detail's "telemetry stored" reads the latest of them, and a pass is reachable for ever**
      (ground), so the **newest settled event of each contact is kept with no age limit** and only one a
      newer settled event of the same contact has superseded ages out, past the class days (an anti-join
      on a newer event of the subject, through the partial index).
    * `health` (`operational_event_health_days`, 90): `source_health_*`, written on a change of a source's
      health (diagnostic; ground).
    * `capability` (`operational_event_capability_days`, the high-volume default): `source_capability_*`,
      which dashboard source execution writes once per resolve.
    * `observable` (`operational_event_observable_days`, the observation retention): operational
      observable samples and state changes.

  Events of a replay run (`replay_run_id` set) are not touched.

  A chunk takes one class at a time (the cursor), deletes the oldest `chunk_rows` of its expired rows by
  `occurred_at` (the `(kind, occurred_at)` index starts the scan at the old end), skipping rows another
  transaction holds, and says `:more` until the last class is done.
  """

  @behaviour Cadence.Platform.Persistence.Retention.Rule

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.Persistence.Retention
  alias Cadence.Platform.Repo

  @runtime ~w(managed_action_requested managed_capability_initialized managed_capability_record_handled
              managed_capability_timer_handled managed_timer_canceled managed_timer_fired
              managed_timer_scheduled transport_action_requested transport_control_input_handled
              transport_event_handled transport_initialized transport_timer_canceled
              transport_timer_fired transport_timer_handled transport_timer_scheduled)
  @watermark ~w(source_watermark_observed source_watermark_advanced source_watermark_changed
                source_watermark_retreated source_watermark_caught_up source_watermark_unknown)
  @settled ~w(source_watermark_settled)
  @health ~w(source_health_degraded source_health_recovered source_health_unavailable
             source_health_unknown)
  @capability ~w(source_capability_fallback source_capability_native source_capability_unknown
                 source_capability_unsupported)
  @observable ~w(operational_observable_metric_sampled operational_observable_state_changed)

  # Kept until their owner sets days (#771): audit and timeline history. A new `Event.Kind` must land in
  # a class above or here: the retention test makes the split total.
  @kept ~w(activation_resumed activation_superseded binding_set_activated catalog_revision_registered
           contact_scid_mismatch contact_window_moved dashboard_archived dashboard_config_changed
           dashboard_comparison_review_requested dashboard_comparison_review_resolved
           dashboard_health_snapshot_captured dashboard_limit_selected_clock
           dashboard_publish_readiness_checked dashboard_published dashboard_restored
           dashboard_reverted limit_definition_activated limit_definition_disabled
           limit_definition_lifecycle_unknown limit_definition_registered limit_definition_retired
           limit_definition_superseded provider_audit_recorded realized_contact_ended_early
           realized_contact_interval scheduled_contact_canceled scheduled_contact_interval
           source_binding_changed source_binding_disabled source_binding_enabled
           source_binding_registered source_binding_superseded
           source_credential_material_resolution_denied source_credential_material_resolution_failed
           source_credential_material_resolved telemetry_observation_marked_advisory
           telemetry_observation_marked_canonical telemetry_observation_marked_conflict
           telemetry_observation_marked_superseded)

  @type class :: %{
          required(:name) => atom(),
          required(:kinds) => [binary()],
          required(:days) => pos_integer(),
          optional(:keep_newest_per_subject?) => boolean()
        }

  @doc "The classes of kinds that age out, with their days under `settings`."
  @spec classes(keyword()) :: [class()]
  def classes(settings \\ Retention.settings()) do
    # A default never ages a kind out inside the longest window a capped event read takes.
    floor = OperationalEvents.max_read_window_days()

    [
      %{
        name: :runtime,
        kinds: @runtime,
        days: Retention.operational_event_days(settings, :runtime, floor)
      },
      %{
        name: :watermark,
        kinds: @watermark,
        days: Retention.operational_event_days(settings, :watermark, floor)
      },
      %{
        name: :settled,
        kinds: @settled,
        days: Retention.operational_event_days(settings, :settled),
        keep_newest_per_subject?: true
      },
      %{
        name: :health,
        kinds: @health,
        days: Retention.operational_event_days(settings, :health)
      },
      %{
        name: :capability,
        kinds: @capability,
        days: Retention.operational_event_days(settings, :capability, floor)
      },
      %{
        name: :observable,
        kinds: @observable,
        days: Retention.operational_event_days(settings, :observable, floor)
      }
    ]
  end

  @doc "The kinds kept until their owner decides (every kind no class covers)."
  @spec kept_kinds() :: [binary()]
  def kept_kinds, do: @kept

  @impl true
  def name, do: :operational_events

  @impl true
  def enabled?(_settings), do: true

  @impl true
  def initial_cursor, do: 0

  @impl true
  def sweep_chunk(index, %DateTime{} = now, settings) do
    classes = classes(settings)

    case Enum.at(classes, index) do
      nil -> {:done, 0, index, fn -> :ok end}
      class -> sweep_class(class, index, length(classes), now, settings)
    end
  end

  # One chunk of one class: `:more` while the class has more or a later class is left.
  defp sweep_class(class, index, count, now, settings) do
    limit = Keyword.fetch!(settings, :chunk_rows)
    deleted = delete(class, now, limit)

    cond do
      deleted == limit -> {:more, deleted, index, fn -> :ok end}
      index == count - 1 -> {:done, deleted, index, fn -> :ok end}
      true -> {:more, deleted, index + 1, fn -> :ok end}
    end
  end

  defp delete(%{kinds: kinds, days: days} = class, now, limit) do
    cutoff = now |> Retention.cutoff(days) |> DateTime.to_naive()

    %{num_rows: deleted} =
      Repo.query!(doomed_sql(class), [kinds, cutoff, limit])

    deleted
  end

  # The class's expired rows, oldest first within each kind: `ORDER BY kind, occurred_at, event_id` is the
  # order of the `(kind, occurred_at, event_id)` index, so a chunk reads the old end of the index and
  # stops at its limit, never sorting the class's whole expired backlog (the test EXPLAINs it).
  @doc false
  @spec doomed_sql(class()) :: binary()
  def doomed_sql(%{keep_newest_per_subject?: true, kinds: [kind]}) do
    # The newest event of each subject (a contact's settled watermark) has no age limit: only one a
    # newer event of the same subject has superseded can go. `kind` is this module's own literal, so
    # the partial index on it applies.
    """
    WITH doomed AS (
      SELECT e.event_id FROM operational_events e
      WHERE e.kind = ANY($1) AND e.occurred_at < $2 AND e.replay_run_id IS NULL
        AND e.subject_id IS NOT NULL
        AND EXISTS (
          SELECT 1 FROM operational_events n
          WHERE n.organization_id = e.organization_id AND n.mission_id = e.mission_id
            AND n.kind = '#{kind}' AND n.replay_run_id IS NULL
            AND n.subject_kind = e.subject_kind AND n.subject_id = e.subject_id
            AND (n.occurred_at, n.event_id) > (e.occurred_at, e.event_id)
        )
      ORDER BY e.kind, e.occurred_at, e.event_id
      LIMIT $3
      FOR UPDATE OF e SKIP LOCKED
    )
    DELETE FROM operational_events e USING doomed d WHERE e.event_id = d.event_id
    """
  end

  def doomed_sql(_class) do
    """
    WITH doomed AS (
      SELECT event_id FROM operational_events
      WHERE kind = ANY($1) AND occurred_at < $2 AND replay_run_id IS NULL
      ORDER BY kind, occurred_at, event_id
      LIMIT $3
      FOR UPDATE SKIP LOCKED
    )
    DELETE FROM operational_events e USING doomed d WHERE e.event_id = d.event_id
    """
  end
end
