defmodule Cadence.OperationalEvents.Retention do
  @moduledoc """
  Retention for `operational_events` (#771, #694): the table the timeline, the event sentences, a
  pass's "telemetry stored" and the dashboards' event sources read, which nothing aged out.

  **By class of kind, and a kind with no class is kept.** A deletion is decided per kind by its owner,
  never defaulted, so `classes/1` names the kinds that may age out and how long; every other kind
  (config and activation, dashboards, limits, contacts, providers and credentials, source health and
  binding, data-management decisions: audit and timeline history) is kept until its owner sets days.
  `kept_kinds/0` names them, and a test makes the split total: a new
  `Event.Kind` can't be added without deciding.

    * `runtime` (`operational_event_runtime_days`, the observation retention): the runtime's capability,
      timer and action records (`managed_*`, `transport_*`), written at the ingest rate.
    * `watermark` (`operational_event_watermark_days`, `watermark_event_days`): the watermark
      transitions `data_source_watermark_events` already ages out (the current state is the status row).
    * `settled` (`operational_event_settled_days`, 90): `source_watermark_settled`, one per contact:
      **a pass detail's "telemetry stored" reads the latest of them**, so it outlives the pass's page.
    * `observable` (`operational_event_observable_days`, the observation retention): operational
      observable samples and state changes.

  Events of a replay run (`replay_run_id` set) are not touched.

  A chunk takes one class at a time (the cursor), deletes the oldest `chunk_rows` of its expired rows by
  `occurred_at` (the `(kind, occurred_at)` index starts the scan at the old end), skipping rows another
  transaction holds, and says `:more` until the last class is done.
  """

  @behaviour Cadence.Persistence.Retention.Rule

  alias Cadence.Persistence.Retention
  alias Cadence.Repo

  @runtime ~w(managed_action_requested managed_capability_initialized managed_capability_record_handled
              managed_capability_timer_handled managed_timer_canceled managed_timer_fired
              managed_timer_scheduled transport_action_requested transport_control_input_handled
              transport_event_handled transport_initialized transport_timer_canceled
              transport_timer_fired transport_timer_handled transport_timer_scheduled)
  @watermark ~w(source_watermark_observed source_watermark_advanced source_watermark_changed
                source_watermark_retreated source_watermark_caught_up source_watermark_unknown)
  @settled ~w(source_watermark_settled)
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
           source_binding_registered source_binding_superseded source_capability_fallback
           source_capability_native source_capability_unknown source_capability_unsupported
           source_credential_material_resolution_denied source_credential_material_resolution_failed
           source_credential_material_resolved source_health_degraded source_health_recovered
           source_health_unavailable source_health_unknown telemetry_observation_marked_advisory
           telemetry_observation_marked_canonical telemetry_observation_marked_conflict
           telemetry_observation_marked_superseded)

  @type class :: %{name: atom(), kinds: [binary()], days: pos_integer()}

  @doc "The classes of kinds that age out, with their days under `settings`."
  @spec classes(keyword()) :: [class()]
  def classes(settings \\ Retention.settings()) do
    [
      %{
        name: :runtime,
        kinds: @runtime,
        days: Retention.operational_event_days(settings, :runtime)
      },
      %{
        name: :watermark,
        kinds: @watermark,
        days: Retention.operational_event_days(settings, :watermark)
      },
      %{
        name: :settled,
        kinds: @settled,
        days: Retention.operational_event_days(settings, :settled)
      },
      %{
        name: :observable,
        kinds: @observable,
        days: Retention.operational_event_days(settings, :observable)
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

  defp delete(%{kinds: kinds, days: days}, now, limit) do
    cutoff = now |> Retention.cutoff(days) |> DateTime.to_naive()

    %{num_rows: deleted} =
      Repo.query!(
        """
        WITH doomed AS (
          SELECT event_id FROM operational_events
          WHERE kind = ANY($1) AND occurred_at < $2 AND replay_run_id IS NULL
          ORDER BY occurred_at, event_id
          LIMIT $3
          FOR UPDATE SKIP LOCKED
        )
        DELETE FROM operational_events e USING doomed d WHERE e.event_id = d.event_id
        """,
        [kinds, cutoff, limit]
      )

    deleted
  end
end
