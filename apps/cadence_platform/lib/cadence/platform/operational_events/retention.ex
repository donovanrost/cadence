defmodule Cadence.Platform.OperationalEvents.Retention do
  @moduledoc """
  Retention for `operational_events` (#771, #694): the table the timeline, the event sentences, a
  pass's "telemetry stored" and the dashboards' event sources read, which nothing aged out.

  **By class of kind, and a kind with no class is kept.** A deletion is decided per kind by its owner,
  never defaulted: each plane's vocabulary (`Contracts.Vocabulary`) declares every kind it writes with
  the retention class that may age it out, or `:kept` (audit and timeline history, kept until its owner
  sets days), and declares the classes it owns. `classes/2` merges the registered declarations;
  `kept_kinds/1` names the kept ones. A kind can't be registered without that decision.

  A class is named by its settings key: `operational_event_<name>_days`
  (`Cadence.Platform.Retention.operational_event_days/3`). A class with `floor_window?`
  defaults to at least the longest capped read (`OperationalEvents.max_read_window_days/0`), so a capped
  read never meets a missing oldest day, which would read as "nothing happened". A class with
  `keep_newest_per_subject?` keeps the newest event of each subject with no age limit and ages out only
  one a newer event of the same subject has superseded (an anti-join through the partial index): a
  pass detail's "telemetry stored" reads the latest settled event of a contact, and a pass is reachable
  for ever.

  Events of a replay run (`replay_run_id` set) are not touched.

  A chunk takes one class at a time (the cursor), in the order the vocabularies declare them, deletes the oldest `chunk_rows`
  of its expired rows by `occurred_at` (the `(kind, occurred_at)` index starts the scan at the old
  end), skipping rows another transaction holds, and says `:more` until the last class is done.
  """

  @behaviour Cadence.Platform.Retention.Contracts.Rule

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Registry
  alias Cadence.Platform.Repo
  alias Cadence.Platform.Retention

  @type class :: %{
          required(:name) => atom(),
          required(:kinds) => [binary()],
          required(:days) => pos_integer(),
          optional(:keep_newest_per_subject?) => boolean()
        }

  @doc "The classes of kinds that age out, with their days under `settings`."
  @spec classes(keyword(), Registry.snapshot() | nil) :: [class()]
  def classes(settings \\ Retention.settings(), snapshot \\ nil) do
    snapshot = snapshot || OperationalEvents.snapshot()
    floor = OperationalEvents.max_read_window_days()

    snapshot.classes
    |> Enum.map(fn spec ->
      %{
        name: spec.name,
        kinds: kinds_of(snapshot, spec.name),
        days:
          Retention.operational_event_days(
            settings,
            spec.name,
            if(Map.get(spec, :floor_window?, false), do: floor, else: 0)
          )
      }
      |> maybe_keep_newest(spec)
    end)
  end

  defp maybe_keep_newest(class, %{keep_newest_per_subject?: true}),
    do: Map.put(class, :keep_newest_per_subject?, true)

  defp maybe_keep_newest(class, _spec), do: class

  defp kinds_of(snapshot, class) do
    for({kind, ^class} <- snapshot.retention, do: Atom.to_string(kind)) |> Enum.sort()
  end

  @doc "The kinds kept until their owner decides (registered with retention `:kept`)."
  @spec kept_kinds(Registry.snapshot() | nil) :: [binary()]
  def kept_kinds(snapshot \\ nil) do
    snapshot = snapshot || OperationalEvents.snapshot()
    for {kind, :kept} <- snapshot.retention, do: Atom.to_string(kind)
  end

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
      SELECT e.event_id FROM platform.operational_events e
      WHERE e.kind = ANY($1) AND e.occurred_at < $2 AND e.replay_run_id IS NULL
        AND e.subject_id IS NOT NULL
        AND EXISTS (
          SELECT 1 FROM platform.operational_events n
          WHERE n.organization_id = e.organization_id AND n.mission_id = e.mission_id
            AND n.kind = '#{kind}' AND n.replay_run_id IS NULL
            AND n.subject_kind = e.subject_kind AND n.subject_id = e.subject_id
            AND (n.occurred_at, n.event_id) > (e.occurred_at, e.event_id)
        )
      ORDER BY e.kind, e.occurred_at, e.event_id
      LIMIT $3
      FOR UPDATE OF e SKIP LOCKED
    )
    DELETE FROM platform.operational_events e USING doomed d WHERE e.event_id = d.event_id
    """
  end

  def doomed_sql(_class) do
    """
    WITH doomed AS (
      SELECT event_id FROM platform.operational_events
      WHERE kind = ANY($1) AND occurred_at < $2 AND replay_run_id IS NULL
      ORDER BY kind, occurred_at, event_id
      LIMIT $3
      FOR UPDATE SKIP LOCKED
    )
    DELETE FROM platform.operational_events e USING doomed d WHERE e.event_id = d.event_id
    """
  end
end
