defmodule Cadence.Workspace.MissionTimeline do
  @moduledoc """
  Canonical mission timeline read boundary.

  It combines the durable mission-events projection with operational events
  that have not yet earned an eager projection. Persisted projection rows win
  on identity collisions so richer family-specific entries remain canonical.
  """

  alias Cadence.Contacts.OffPlanBookingEvents
  alias Cadence.Contribution.MissionEvents.Entry
  alias Cadence.Fleet.ConfigRevisionEvents
  alias Cadence.Fleet.Directory
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Workspace.EventLog.Classify
  alias Cadence.Workspace.MissionEvents
  alias Cadence.Workspace.MissionEvents.Projection, as: MissionEventProjection
  alias Cadence.Workspace.MissionTimeline.Filter

  @spec list_for_mission(binary(), binary(), keyword()) :: [Entry.t()]
  def list_for_mission(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    page_for_mission(organization_id, mission_id, opts).entries
  end

  @doc """
  Reads a bounded portion of canonical history with a stable exclusive continuation.

  Every filter is part of each store's own read (`MissionTimeline.Filter`), and each store gives
  one keyset page of `limit + 1` rows: the page is the merge of two bounded pages, complete down to
  the older of the two stores' last rows (`frontier`), and the continuation resumes there.

  Options: `:category`, `:kind` (raw kinds), `:console_kinds` (`EventLog.Classify.kind/1` values),
  `:severity`, `:severity_at_least` (`:caution | :critical`, a superset: the caller applies the exact
  rule), `:raw_kinds` (`{exact, prefixes}` from `EventLog.RawKinds.sql/1`, exact and prefixes
  together), `:spacecraft_id` (one or a list), `:from_occurred_at`, `:to_occurred_at`, `:cursor`,
  `:exclude_housekeeping`, `:limit`.

  `config_revisions: true` also merges applied configuration revisions
  (`Cadence.Fleet.ConfigRevisionEvents`; mission-wide, so not with a `spacecraft_id` filter).
  `off_plan_bookings: true` merges off-plan bookings (`Cadence.Contacts.OffPlanBookingEvents`, L15).
  Either is read only when the page's filters can select it.
  """
  def page_for_mission(organization_id, mission_id, opts \\ []) do
    case Keyword.get(opts, :spacecraft_id) do
      [] -> %{entries: [], next_cursor: nil}
      _named_or_all -> read_page(organization_id, mission_id, opts)
    end
  end

  defp read_page(organization_id, mission_id, opts) do
    limit = Keyword.get(opts, :limit, 100)
    scope = spacecraft_scope(organization_id, mission_id, Keyword.get(opts, :spacecraft_id))

    projected =
      MissionEvents.list_for_mission(
        organization_id,
        mission_id,
        projected_read_opts(opts, limit + 1, scope)
      )

    operational =
      OperationalEvents.list_events(
        organization_id,
        mission_id,
        operational_read_opts(opts, limit + 1, scope)
      )

    {projected, projected_frontier} = portion(projected, limit, &cursor/1)
    {operational, operational_frontier} = portion(operational, limit, &operational_cursor/1)

    frontier =
      [projected_frontier, operational_frontier]
      |> Enum.reject(&is_nil/1)
      |> Enum.max_by(&cursor_key/1, fn -> nil end)

    operational_entries =
      Enum.flat_map(operational, &MissionEventProjection.project_operational_event/1)

    overrides =
      MissionEvents.fetch_many_for_mission(
        organization_id,
        mission_id,
        Enum.map(operational_entries, & &1.mission_event_id)
      )

    entries =
      (operational_entries ++
         overrides ++
         projected ++
         config_revisions(organization_id, mission_id, opts) ++
         off_plan_bookings(organization_id, mission_id, opts))
      |> Map.new(&{&1.mission_event_id, &1})
      |> Map.values()

    endpoints = endpoint_spacecraft(organization_id, mission_id, entries)

    matching =
      entries
      |> Enum.map(&enrich_spacecraft(&1, endpoints))
      |> Enum.filter(
        &(matches?(&1, opts) and before_cursor?(&1, Keyword.get(opts, :cursor)) and
            covered?(&1, frontier))
      )
      |> Enum.sort_by(&entry_key/1, :desc)

    visible = Enum.take(matching, limit)

    next_cursor =
      cond do
        length(matching) > limit and visible != [] -> cursor(List.last(visible))
        frontier != nil and visible != [] -> cursor(List.last(visible))
        frontier != nil -> frontier
        true -> nil
      end

    %{entries: visible, next_cursor: next_cursor}
  end

  # The spacecraft a filter names and their source endpoints (one read), for the stores' predicates.
  defp spacecraft_scope(_organization_id, _mission_id, nil), do: {nil, []}

  defp spacecraft_scope(organization_id, mission_id, spacecraft_ids) do
    ids = spacecraft_ids |> List.wrap() |> Enum.uniq()

    endpoints =
      organization_id
      |> Directory.source_endpoints_by_spacecraft(mission_id, ids)
      |> Map.values()
      |> List.flatten()
      |> Enum.map(& &1.id)

    {ids, endpoints}
  end

  defp config_revisions(organization_id, mission_id, opts) do
    if Keyword.get(opts, :config_revisions, false) and is_nil(Keyword.get(opts, :spacecraft_id)) and
         selectable?(
           opts,
           "config",
           ~w(config_revision_applied config_revision_rolled_back),
           :operations
         ),
       do:
         ConfigRevisionEvents.entries(
           organization_id,
           mission_id,
           Keyword.take(opts, [:from_occurred_at, :to_occurred_at])
         ),
       else: []
  end

  defp off_plan_bookings(organization_id, mission_id, opts) do
    if Keyword.get(opts, :off_plan_bookings, false) and
         selectable?(opts, "contact", ~w(contact_booked_off_plan), :transport),
       do:
         OffPlanBookingEvents.entries(
           organization_id,
           mission_id,
           Keyword.take(opts, [:from_occurred_at, :to_occurred_at])
         ),
       else: []
  end

  # Whether the page's filters can select an extra source's entries (their console kind, raw
  # kinds and category), so a page that cannot select them does not read them.
  defp selectable?(opts, console_kind, raw_kinds, category) do
    console_kinds = Keyword.get(opts, :console_kinds)
    wanted_raw = opts |> Keyword.get(:kind) |> List.wrap() |> Enum.map(&to_string/1)

    (console_kinds in [nil, []] or console_kind in console_kinds) and
      (wanted_raw == [] or Enum.any?(raw_kinds, &(&1 in wanted_raw))) and
      atom_matches?(category, Keyword.get(opts, :category))
  end

  defp portion(entries, limit, to_cursor) do
    visible = Enum.take(entries, limit)
    frontier = if length(entries) > limit, do: to_cursor.(List.last(visible)), else: nil
    {visible, frontier}
  end

  defp cursor(entry),
    do: %{occurred_at: entry.occurred_at, mission_event_id: entry.mission_event_id}

  defp operational_cursor(event),
    do: %{
      occurred_at: event.effective_at || event.occurred_at,
      mission_event_id: "mission_event:" <> event.event_id
    }

  defp entry_key(entry),
    do: {DateTime.to_unix(entry.occurred_at, :microsecond), entry.mission_event_id}

  defp cursor_key(cursor),
    do: {DateTime.to_unix(cursor.occurred_at, :microsecond), cursor.mission_event_id}

  defp covered?(_entry, nil), do: true
  defp covered?(entry, frontier), do: entry_key(entry) >= cursor_key(frontier)
  defp before_cursor?(_entry, nil), do: true
  defp before_cursor?(entry, cursor), do: entry_key(entry) < cursor_key(cursor)

  @spec fetch_for_mission(binary(), binary(), binary()) ::
          {:ok, Entry.t()} | {:error, :mission_event_not_found}
  def fetch_for_mission(organization_id, mission_id, mission_event_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(mission_event_id) do
    result =
      case MissionEvents.fetch_for_mission(organization_id, mission_id, mission_event_id) do
        {:ok, %Entry{} = entry} ->
          {:ok, entry}

        {:error, :mission_event_not_found} ->
          fetch_operational_event(organization_id, mission_id, mission_event_id)
      end

    case result do
      {:ok, entry} ->
        {:ok, enrich_spacecraft(entry, endpoint_spacecraft(organization_id, mission_id, [entry]))}

      error ->
        error
    end
  end

  defp fetch_operational_event(organization_id, mission_id, "mission_event:" <> event_id) do
    case OperationalEvents.fetch_event(organization_id, mission_id, event_id) do
      {:ok, event} ->
        event
        |> MissionEventProjection.project_operational_event()
        |> Enum.find(&(&1.mission_event_id == "mission_event:#{event_id}"))
        |> case do
          %Entry{} = entry -> {:ok, entry}
          nil -> {:error, :mission_event_not_found}
        end

      {:error, :not_found} ->
        {:error, :mission_event_not_found}
    end
  end

  defp fetch_operational_event(_organization_id, _mission_id, _mission_event_id),
    do: {:error, :mission_event_not_found}

  defp projected_read_opts(opts, source_limit, {spacecraft_ids, endpoints}) do
    opts
    |> Keyword.take([
      :category,
      :kind,
      :severity,
      :cursor,
      :from_occurred_at,
      :to_occurred_at,
      :exclude_housekeeping
    ])
    |> Keyword.put(:where, store_filter(opts, spacecraft_ids, endpoints, :projected))
    |> Keyword.put(:limit, source_limit)
    |> Keyword.put(:order, :desc)
  end

  defp store_filter(opts, spacecraft_ids, endpoints, store) do
    [
      Filter.console_kind(Keyword.get(opts, :console_kinds), store),
      projected_spacecraft(spacecraft_ids, endpoints, store),
      Filter.severity_at_least(Keyword.get(opts, :severity_at_least), store),
      raw_kinds(Keyword.get(opts, :raw_kinds), store)
    ]
    |> Enum.reduce(nil, &Filter.both(&2, &1))
  end

  # The operational store reads a spacecraft by probe (`spacecraft_probe`, below), not by predicate.
  defp projected_spacecraft(ids, endpoints, :projected), do: Filter.spacecraft(ids, endpoints)
  defp projected_spacecraft(_ids, _endpoints, :operational), do: nil

  defp operational_probe(nil, _endpoints), do: nil
  defp operational_probe(ids, endpoints), do: {ids, endpoints}

  defp raw_kinds(nil, _store), do: nil
  defp raw_kinds({exact, prefixes}, store), do: Filter.raw_kinds(exact, prefixes, store)

  defp housekeeping_patterns(true), do: MissionEvents.housekeeping_kind_patterns()
  defp housekeeping_patterns(_keep), do: []

  defp operational_read_opts(opts, source_limit, {spacecraft_ids, endpoints}) do
    opts
    |> Keyword.take([:kind, :from_occurred_at, :to_occurred_at, :cursor])
    |> Keyword.put(:where, store_filter(opts, spacecraft_ids, endpoints, :operational))
    |> Keyword.put(:spacecraft_probe, operational_probe(spacecraft_ids, endpoints))
    |> Keyword.put(
      :exclude_kinds_like,
      housekeeping_patterns(Keyword.get(opts, :exclude_housekeeping))
    )
    |> Keyword.put(:category, operational_categories(Keyword.get(opts, :category)))
    |> Keyword.put(:time_axis, :effective)
    |> Keyword.put(:limit, source_limit)
    |> Keyword.put(:order, :desc)
  end

  defp operational_categories(nil), do: nil

  defp operational_categories(categories) do
    categories = Enum.map(List.wrap(categories), &to_string/1)

    if "runtime" in categories,
      do: nil,
      else: Enum.flat_map(categories, &operational_category/1) |> Enum.uniq()
  end

  defp operational_category("operations"), do: [:contact, :commanding, :dashboard]
  defp operational_category("health"), do: [:limits, :data_source, :source_credential]
  defp operational_category("transport"), do: [:comms]
  defp operational_category(_), do: []

  defp endpoint_spacecraft(organization_id, mission_id, entries) do
    ids =
      entries |> Enum.filter(&is_nil(&1.spacecraft_id)) |> Enum.flat_map(&source_endpoint_refs/1)

    Directory.spacecraft_ids_of_source_endpoints(organization_id, mission_id, ids)
  end

  defp enrich_spacecraft(%Entry{spacecraft_id: nil} = entry, endpoint_spacecraft) do
    spacecraft_ids =
      entry
      |> source_endpoint_refs()
      |> Enum.map(&Map.get(endpoint_spacecraft, &1))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    case spacecraft_ids do
      [spacecraft_id] -> %{entry | spacecraft_id: spacecraft_id}
      _none_or_ambiguous -> entry
    end
  end

  defp enrich_spacecraft(%Entry{} = entry, _endpoint_spacecraft), do: entry

  defp source_endpoint_refs(%Entry{} = entry) do
    metadata = if is_map(entry.metadata), do: entry.metadata, else: %{}
    scope = map_value(metadata, "scope", :scope)
    payload = map_value(metadata, "payload", :payload)

    references =
      map_value(scope, "source_endpoint_refs", :source_endpoint_refs) ||
        map_value(payload, "source_endpoint_refs", :source_endpoint_refs) || []

    [entry.source_endpoint_ref | List.wrap(references)]
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
  end

  defp map_value(map, string_key, atom_key) when is_map(map),
    do: Map.get(map, string_key) || Map.get(map, atom_key)

  defp map_value(_, _, _), do: nil

  defp matches?(entry, opts) do
    atom_matches?(entry.category, Keyword.get(opts, :category)) and
      atom_matches?(entry.kind, Keyword.get(opts, :kind)) and
      atom_matches?(entry.severity, Keyword.get(opts, :severity)) and
      console_kind_matches?(entry, Keyword.get(opts, :console_kinds)) and
      value_matches?(entry.spacecraft_id, Keyword.get(opts, :spacecraft_id)) and
      after_or_at?(entry.occurred_at, Keyword.get(opts, :from_occurred_at)) and
      before?(entry.occurred_at, Keyword.get(opts, :to_occurred_at))
  end

  defp console_kind_matches?(_entry, kinds) when kinds in [nil, []], do: true
  defp console_kind_matches?(entry, kinds), do: Classify.kind(entry) in kinds

  defp atom_matches?(_value, nil), do: true

  defp atom_matches?(value, expected) do
    to_string(value) in Enum.map(List.wrap(expected), &to_string/1)
  end

  defp value_matches?(_value, nil), do: true
  defp value_matches?(value, expected) when is_list(expected), do: value in expected
  defp value_matches?(value, expected), do: value == expected

  defp after_or_at?(_occurred_at, nil), do: true

  defp after_or_at?(occurred_at, %DateTime{} = from),
    do: DateTime.compare(occurred_at, from) in [:gt, :eq]

  defp before?(_occurred_at, nil), do: true
  defp before?(occurred_at, %DateTime{} = to), do: DateTime.compare(occurred_at, to) == :lt
end
