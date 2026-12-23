defmodule Cadence.Platform.OperationalEvents do
  @moduledoc """
  Durable operational event store.

  Operational events are the canonical append-only facts that project into mission timelines,
  dashboard overlays, audit views and interval projections. The store keeps them opaquely: it
  validates the envelope and persists, fetches and lists it, ages rows out by retention class, and
  names no plane. Each plane registers the kinds it writes (`Contracts.Vocabulary`, listed under
  `config :cadence_platform, :operational_event_vocabularies`) and builds its own events from its own records
  (its `Contracts.OperationalEvents` module). Readers (the Workspace read features) interpret the payloads.
  """

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.OperationalEvents.Contracts.Registry
  alias Cadence.Platform.OperationalEvents.EventQuery
  alias Cadence.Platform.OperationalEvents.EventRow, as: OperationalEventRow
  alias Cadence.Platform.Repo
  alias Ecto.Changeset

  @max_read_window_days 31

  @doc """
  The longest window the console's capped event reads take (the density and raw-kind reads), in days.
  The retention classes of the high-volume kinds default to at least this (`OperationalEvents.Retention`),
  so a capped read never meets a missing oldest day, which would read as "nothing happened".
  """
  @spec max_read_window_days() :: pos_integer()
  def max_read_window_days, do: @max_read_window_days

  @spec persist_event(Event.t()) :: {:ok, Event.t()} | {:error, term()}
  def persist_event(%Event{} = event) do
    persist_event(Repo, event)
  end

  @spec persist_event(module(), Event.t()) :: {:ok, Event.t()} | {:error, term()}
  def persist_event(repo, %Event{} = event) when is_atom(repo) do
    event
    |> OperationalEventRow.changeset()
    |> repo.insert(
      on_conflict: {:replace, OperationalEventRow.upsert_fields()},
      conflict_target: [:event_id]
    )
    |> case do
      {:ok, %OperationalEventRow{} = row} ->
        {:ok, OperationalEventRow.to_domain(row)}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec persist_events(module(), [Event.t()]) :: {:ok, [Event.t()]} | {:error, term()}
  def persist_events(_repo, []), do: {:ok, []}

  def persist_events(repo, events) when is_atom(repo) and is_list(events) do
    inserted_at = DateTime.utc_now()
    rows = Enum.map(events, &OperationalEventRow.insert_attrs(&1, inserted_at))

    case repo.insert_all(OperationalEventRow, rows,
           on_conflict: {:replace, OperationalEventRow.upsert_fields()},
           conflict_target: [:event_id]
         ) do
      {count, _returned} when count >= 0 -> {:ok, events}
      other -> {:error, other}
    end
  end

  @spec fetch_event(binary()) :: {:ok, Event.t()} | {:error, :not_found}
  def fetch_event(event_id), do: EventQuery.fetch_event(event_id)

  @spec fetch_event(binary(), binary(), binary()) :: {:ok, Event.t()} | {:error, :not_found}
  def fetch_event(organization_id, mission_id, event_id),
    do: EventQuery.fetch_event(organization_id, mission_id, event_id)

  @doc false
  @spec list_all_events(binary()) :: [Event.t()]
  def list_all_events(mission_id), do: EventQuery.list_all_events(mission_id)

  @doc """
  Lists a mission's events, newest first by default. See `EventQuery.list_events/3` for the options
  (`:kind`, `:subject_id`, `:from_occurred_at`, `:exclude_kinds_like`, `select: :envelope`, ...).
  """
  @spec list_events(binary(), keyword()) :: [Event.t()]
  def list_events(mission_id, opts \\ []), do: EventQuery.list_events(mission_id, opts)

  @spec list_events(binary(), binary() | [binary()], keyword()) :: [Event.t()]
  def list_events(organization_id, mission_id, opts),
    do: EventQuery.list_events(organization_id, mission_id, opts)

  @doc false
  @spec explain_events(binary(), binary(), keyword()) :: term()
  def explain_events(organization_id, mission_id, opts),
    do: EventQuery.explain_events(organization_id, mission_id, opts)

  @doc "The vocabulary modules registered with the event store (composition config)."
  @spec vocabularies() :: [module()]
  def vocabularies,
    do: Application.get_env(:cadence_platform, :operational_event_vocabularies, [])

  @doc "The registered vocabularies merged into one snapshot; take one per call and pass it down."
  @spec snapshot() :: Registry.snapshot()
  def snapshot, do: Registry.snapshot(vocabularies())

  @doc "Every event kind the registered vocabularies declare."
  @spec registered_kinds() :: [atom()]
  def registered_kinds, do: snapshot().kind_names
end
