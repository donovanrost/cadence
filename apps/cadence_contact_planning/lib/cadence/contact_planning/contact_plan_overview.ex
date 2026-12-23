defmodule Cadence.ContactPlanning.ContactPlanOverview do
  @moduledoc """
  Contact plan reads for the console scheduling screens (K1/K2): the plans
  list (S6), one plan version with totals and passes, and demand per
  spacecraft (S2) from the version's persisted coverage. Callers authorize
  first.

  A plan's day window is derived from its selected passes (the earliest start
  and the latest end), since plans don't store a horizon.
  """

  import Ecto.Query

  alias Cadence.ContactPlanning.Planner
  alias Cadence.ContactPlanning.Plans, as: PlanRecords
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.GroundStations.Contracts.StationRefs

  alias Cadence.ContactPlanning.Plans.Contracts.{
    ContactOpportunitySnapshot,
    ContactPlan,
    ContactPlanVersion
  }

  alias Cadence.ContactPlanning.ContactPlanOverview.Demand
  alias Cadence.ContactPlanning.{PlanApproval, PlanMeasures, PlanRounds}
  alias Cadence.ContactPlanning.Planner.RepairLinks
  alias Cadence.ContactPlanning.Planner.Store.FleetPlanningRunRow
  alias Cadence.ContactPlanning.{PlanSupersession, StationConflicts}
  alias Cadence.Contacts.PassListenerOverlap
  alias Cadence.GroundNetwork.ProviderSetup
  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Accounts.Contracts.ActorRef
  alias Cadence.Platform.Repo

  @list_cap 100
  @passes_page 500
  @passes_page_max 1_000

  @doc """
  The plans of a mission, newest first (at most #{@list_cap}), each with its totals and its
  effective state (`Planner.plan_states/4`). One statement
  reads the plans with their pass totals. Filters: `:state`, and `:day` (a `Date`) or `:from` and
  `:until` (`Date`s, inclusive) for the plans whose first pass starts in those UTC days; the cap
  applies after them.
  """
  @spec list(binary(), binary(), map()) :: [map()]
  def list(organization_id, mission_id, filters) do
    rows =
      PlanRecords.list_plan_summaries(
        organization_id,
        mission_id,
        list_opts(filters) ++ [limit: @list_cap, window: window(filters)]
      )

    ids = Enum.map(rows, & &1.contact_plan_id)

    superseded =
      PlanSupersession.check_many(
        organization_id,
        mission_id,
        Enum.map(
          rows,
          &%{
            contact_plan_id: &1.contact_plan_id,
            lifecycle_state: &1.lifecycle_state,
            refs: PlanSupersession.refs(&1.requirement_refs)
          }
        )
      )

    repairs = repairs_for(organization_id, mission_id, ids)
    # #468: one name lookup for every plan's author.
    names = Accounts.actor_names(organization_id, Enum.map(rows, &author/1))

    summaries =
      Enum.map(rows, fn row ->
        row
        |> summary(Map.get(superseded, row.contact_plan_id), names)
        |> Map.put(:repair_of, Map.get(repairs, row.contact_plan_id))
      end)

    # The state operators see (`Planner.plan_state/5`), the items of the executing plans read once.
    states =
      Planner.plan_states(
        organization_id,
        mission_id,
        Enum.zip_with(
          rows,
          summaries,
          &%{id: &2.id, state: &2.state, approved_version: &1.approved_version}
        )
      )

    Enum.map(summaries, &%{&1 | state: Map.fetch!(states, &1.id)})
  end

  @doc """
  The plan the planner opens for a day, from that day's `list/3` rows (newest first): the first base
  plan (never a repair proposal) that is not `:superseded` or `:canceled`; else the newest base plan
  when it is a superseded draft that says why (shown dimmed, so the work is not lost silently); else
  `nil`. The one place this rule lives; the console reads the answer from `GET /contact-plans/current`.
  """
  @spec plan_of_day([map()]) :: map() | nil
  def plan_of_day(rows) do
    base = Enum.filter(rows, &is_nil(&1.repair_of))

    case Enum.find(base, &(&1.state not in [:superseded, :canceled])) do
      nil ->
        newest = List.first(base)
        if newest && newest.state == :superseded && newest.superseded, do: newest

      current ->
        current
    end
  end

  @doc """
  The open drafts a save of `subject` (`{:template, id}` or `{:requirement, id}`) would
  supersede: `[%{plan: %{id, version}, day, author, state}]`. Nothing is written.
  """
  @spec would_supersede(binary(), binary(), {:template | :requirement, binary()}) :: [map()]
  def would_supersede(organization_id, mission_id, subject) do
    ids =
      organization_id
      |> PlanSupersession.would_supersede(mission_id, subject)
      |> MapSet.new(fn {plan, _version} -> plan.contact_plan_id end)

    organization_id
    |> list(mission_id, %{state: :draft})
    |> Enum.filter(&MapSet.member?(ids, &1.id))
    |> Enum.map(fn row ->
      %{
        plan: %{id: row.id, version: row.version},
        day: row.window.from && DateTime.to_date(row.window.from),
        author: row.author,
        state: row.state
      }
    end)
  end

  @doc """
  One plan at its current (or given) version, with totals and a page of its selected passes
  (`opts[:offset]`, `opts[:limit]`: the first #{@passes_page} by default, at most #{@passes_page_max}).
  `passes_page` says how many there are in all; the rest come from `passes_page/6`. Totals,
  conflicts and demand are the whole plan's, the listener overlap is read for the page only.
  """
  @spec plan(binary(), binary(), binary(), pos_integer() | nil, keyword()) ::
          {:ok, map()} | {:error, :plan_not_found}
  def plan(organization_id, mission_id, plan_id, version_number \\ nil, opts \\ []) do
    with {:ok, summary, _records} <-
           plan_with_records(organization_id, mission_id, plan_id, version_number, opts),
         do: {:ok, summary}
  end

  @doc """
  `plan/5` and the plan and version it read (`%{plan: ContactPlan, version: ContactPlanVersion}`,
  the version being the one shown), for a caller that reads more of the same plan and passes them
  on rather than reading them again.
  """
  @spec plan_with_records(binary(), binary(), binary(), pos_integer() | nil, keyword()) ::
          {:ok, map(),
           %{
             plan: ContactPlan.t(),
             version: ContactPlanVersion.t(),
             stations: map(),
             execution: map() | nil,
             runs: [struct()]
           }}
          | {:error, :plan_not_found}
  def plan_with_records(organization_id, mission_id, plan_id, version_number \\ nil, opts \\ []) do
    with {:ok, %ContactPlan{} = plan, current} <-
           PlanRecords.fetch_plan(organization_id, mission_id, plan_id),
         {:ok, %ContactPlanVersion{} = version} <-
           version(organization_id, mission_id, plan, current, version_number) do
      passes =
        PlanRecords.selected_snapshots(organization_id, mission_id, plan_id, version.version)

      {offset, limit} = page_bounds(opts)
      page = passes |> Enum.drop(offset) |> Enum.take(limit)
      stations = GroundStations.station_ref_index(organization_id, mission_id)

      # The approved version's execution items, read once for the state, the confirmation and the
      # provider freeze (the plan detail's `PlanDetail.build/3` takes them from `records`).
      execution =
        if is_integer(plan.approved_version),
          do:
            Planner.execution_read(organization_id, mission_id, plan_id,
              records: %{plan: plan, version: version}
            )

      availability =
        StationConflicts.check(organization_id, mission_id, passes, stations: stations)

      conflicts = conflicts(version) ++ availability.conflicts
      superseded = PlanSupersession.check(organization_id, mission_id, plan, version)

      # The mission's planning runs, read once: the plan's `repair_of` here, then the repair chain
      # and the repair header in the plan detail (`records.runs`).
      runs = RepairLinks.runs(organization_id, mission_id)
      repair_of = repair_of(runs, plan_id)

      approval = PlanApproval.latest(organization_id, mission_id, plan_id, version.version)

      row = row(plan, version, passes)
      names = Accounts.actor_names(organization_id, [author(row)])

      summary =
        row
        |> summary(superseded, names)
        |> Map.put(:repair_of, repair_of)

      coverage = Demand.details(organization_id, mission_id, version, passes, stations: stations)

      detail =
        summary
        |> Map.merge(%{
          # U69 A10: the plan's newest version, for the historical-version banner.
          latest_version: current.version,
          counts: %{summary.counts | conflicts: length(conflicts)},
          ready_to_approve: summary.ready_to_approve and availability.conflicts == [],
          passes: with_overlaps(organization_id, mission_id, page, version, stations),
          passes_page: %{total: length(passes), offset: offset, limit: limit},
          demand: coverage.demand,
          unmet: coverage.unmet,
          provider_freeze:
            provider_freeze(organization_id, mission_id, plan, version, passes, execution),
          conflicts: conflicts,
          at_risk: availability.at_risk,
          approval: approval
        })
        # U36: the round that submitted this version, and the one before it.
        |> Map.merge(PlanRounds.load(organization_id, mission_id, plan_id, version.version))

      {:ok, detail,
       %{
         plan: plan,
         version: version,
         passes: passes,
         stations: stations,
         execution: execution,
         runs: runs
       }}
    else
      _missing -> {:error, :plan_not_found}
    end
  end

  @doc """
  A page of a plan version's selected passes (`plan/5`'s `passes`, the same shape, with the listener
  overlap), for the passes after the first page: `{:ok, %{passes, passes_page}}`.
  """
  @spec passes_page(binary(), binary(), binary(), pos_integer() | nil, keyword()) ::
          {:ok, map()} | {:error, :plan_not_found}
  def passes_page(organization_id, mission_id, plan_id, version_number, opts) do
    with {:ok, %ContactPlan{} = plan, current} <-
           PlanRecords.fetch_plan(organization_id, mission_id, plan_id),
         {:ok, %ContactPlanVersion{} = version} <-
           version(organization_id, mission_id, plan, current, version_number) do
      {offset, limit} = page_bounds(opts)

      page =
        PlanRecords.selected_snapshots_page(
          organization_id,
          mission_id,
          plan_id,
          version.version,
          offset,
          limit
        )

      stations = GroundStations.station_ref_index(organization_id, mission_id)

      total =
        PlanRecords.selected_snapshot_count(organization_id, mission_id, plan_id, version.version)

      {:ok,
       %{
         passes: with_overlaps(organization_id, mission_id, page, version, stations),
         passes_page: %{total: total, offset: offset, limit: limit}
       }}
    else
      _missing -> {:error, :plan_not_found}
    end
  end

  defp page_bounds(opts) do
    offset = max(Keyword.get(opts, :offset, 0), 0)
    limit = opts |> Keyword.get(:limit, @passes_page) |> max(1) |> min(@passes_page_max)
    {offset, limit}
  end

  @doc "S2 demand for a version (`ContactPlanOverview.Demand.demand/4`)."
  defdelegate demand(organization_id, mission_id, version, passes), to: Demand

  # K1's freeze clock: the earliest offer expiry among passes not yet sent to a provider. Before
  # the version is approved or executed that's every selected pass; after, the unplaced items.
  defp provider_freeze(organization_id, mission_id, plan, version, passes, execution) do
    unsent = unsent(plan, version, passes, execution)

    names =
      if unsent == [],
        do: %{},
        else:
          organization_id
          |> ProviderSetup.list_providers(mission_id)
          |> Map.new(&{&1.provider_id, &1.display_name})

    PlanMeasures.provider_freeze(unsent, names)
  end

  defp unsent(%ContactPlan{approved_version: v}, version, passes, execution)
       when v == version.version do
    case execution do
      %{items: [_ | _] = items} ->
        ids =
          for item <- items,
              item.lifecycle_state in [:pending, :requesting],
              item.provider_reservation_id in [nil, ""],
              into: MapSet.new(),
              do: item.contact_opportunity_snapshot_id

        Enum.filter(passes, &MapSet.member?(ids, &1.contact_opportunity_snapshot_id))

      _no_items ->
        passes
    end
  end

  defp unsent(_plan, _version, passes, _execution), do: passes

  # Overlapping selected passes for one spacecraft (they block approval).
  defp conflicts(version) do
    ((version.conflict_document || %{})["items"] || [])
    |> Enum.map(fn item ->
      %{
        code: item["code"],
        spacecraft_id: item["spacecraft_id"],
        snapshot_ids: item["snapshot_ids"] || []
      }
    end)
  end

  defp state(_row, %{} = _superseded), do: :superseded
  defp state(row, nil), do: row.lifecycle_state

  defp ready?(nil, row), do: row.clear and row.passes > 0
  defp ready?(_superseded, _row), do: false

  # What a summary reads of a plan and its version, the shape `Plans.list_plan_summaries/3` reads
  # in one statement; for one plan it is made from the plan, its version and the passes loaded.
  defp row(plan, version, passes) do
    {starts, ends} = span(passes)
    unsatisfied = (version.unsatisfied_document || %{})["requirements"] || []

    %{
      contact_plan_id: plan.contact_plan_id,
      lifecycle_state: plan.lifecycle_state,
      created_by: plan.created_by,
      inserted_at: plan.inserted_at,
      updated_at: plan.updated_at,
      version: version.version,
      version_created_by: version.created_by,
      version_created_at: version.created_at,
      conflicts: length((version.conflict_document || %{})["items"] || []),
      unsatisfied: length(unsatisfied),
      clear: (version.unsatisfied_document || %{})["clear"] == true,
      locked: length(version.locked_snapshot_ids || []),
      passes: length(passes),
      starts_at: starts,
      ends_at: ends,
      seconds: passes |> Enum.map(&DateTime.diff(&1.ends_at, &1.starts_at)) |> Enum.sum()
    }
  end

  # A draft overtaken by newer requirement or template versions reads as `superseded`, with why.
  defp summary(row, superseded, names) do
    %{
      id: row.contact_plan_id,
      version: row.version,
      state: state(row, superseded),
      superseded: superseded,
      window: %{from: row.starts_at, to: row.ends_at},
      author: actor(author(row), names),
      counts: %{
        # The whole plan, kept (locked) passes included: what the Gantt shows.
        passes: row.passes,
        locked: row.locked,
        minutes: div(row.seconds, 60),
        conflicts: row.conflicts,
        unsatisfied: row.unsatisfied
      },
      ready_to_approve: ready?(superseded, row),
      # When the plan was first drafted, and when this version was made.
      created_at: row.inserted_at,
      version_created_at: row.version_created_at,
      updated_at: row.updated_at
    }
  end

  # U58 (b), #361: each pass's listener overlap (null when none).
  defp with_overlaps(org, mission, passes, version, stations) do
    overlaps = PassListenerOverlap.for_plan(org, mission, passes, stations)

    Enum.map(passes, fn snapshot ->
      snapshot
      |> pass(version, stations)
      |> Map.put(:listener_overlap, overlaps[snapshot.contact_opportunity_snapshot_id])
    end)
  end

  defp pass(%ContactOpportunitySnapshot{} = snapshot, version, stations) do
    %{
      snapshot_id: snapshot.contact_opportunity_snapshot_id,
      spacecraft_id: (snapshot.route_binding_document || %{})["spacecraft_id"],
      station: StationRefs.of_snapshot(snapshot, stations),
      starts_at: snapshot.starts_at,
      ends_at: snapshot.ends_at,
      # When the provider stops honouring the offer (K1 'offers expire' count).
      expires_at: snapshot.expires_at,
      synthetic: snapshot.synthetic,
      locked: snapshot.contact_opportunity_snapshot_id in (version.locked_snapshot_ids || [])
    }
  end

  defp version(_org, _mission, _plan, current, nil), do: {:ok, current}

  defp version(organization_id, mission_id, plan, _current, number),
    do: PlanRecords.fetch_plan_version(organization_id, mission_id, plan.contact_plan_id, number)

  defp span([]), do: {nil, nil}

  defp span(passes),
    do:
      {passes |> Enum.map(& &1.starts_at) |> Enum.min(DateTime),
       passes |> Enum.map(& &1.ends_at) |> Enum.max(DateTime)}

  defp window(%{day: %Date{} = day}), do: window(%{from: day, until: day})

  defp window(%{from: %Date{} = from, until: %Date{} = until}),
    do: {midnight(from), midnight(Date.add(until, 1))}

  defp window(_filters), do: nil

  defp midnight(date), do: DateTime.new!(date, ~T[00:00:00.000000], "Etc/UTC")

  defp list_opts(%{state: state}) when is_atom(state) and not is_nil(state),
    do: [lifecycle_state: state]

  defp list_opts(_filters), do: []

  defp author(row), do: row.version_created_by || row.created_by

  # Who made the plan version: a person (`created_by` is usually a user id), Cadence itself for an
  # automatic run (`{kind: "system", name: "Cadence"}`), or nil when it isn't known (ux).
  # #146 (#468): through ActorRef (`names`, one lookup per read under the plan's organization): an
  # active member keeps their id and is named by display name (or nil); anyone else reads id and
  # name nil. A stored document's name (or an email an older one holds) is never shown.
  defp actor("cadence" <> _, _names), do: %{kind: "system", name: "Cadence"}
  defp actor("system" <> _, _names), do: %{kind: "system", name: "Cadence"}

  defp actor(id, names) when is_binary(id) do
    case ActorRef.ref(id, names) do
      # Neither a person nor a service: not known (and its id isn't echoed).
      %{kind: "system"} -> nil
      actor -> actor
    end
  end

  defp actor(%{} = document, names), do: ActorRef.document(document, names)
  defp actor(_other, _names), do: nil

  # Repair runs that proposed the given plans: `%{candidate_plan_id => %{run_id, plan: %{id,
  # version}}}`, where `plan` is the plan being repaired (console: a draft that is a repair
  # proposal says so). Moved here from the run store (Z1-S5b): only this screen asks, and it
  # reads the run rows, which Reads may do.
  # `repairs_for/3`'s entry for one plan, from the mission's planning runs (`RepairLinks.runs/2`).
  defp repair_of(runs, plan_id) do
    case Enum.find(runs, &(&1.candidate_contact_plan_id == plan_id and &1.source_contact_plan_id)) do
      nil ->
        nil

      run ->
        %{
          run_id: run.fleet_planning_run_id,
          plan: %{id: run.source_contact_plan_id, version: run.source_contact_plan_version}
        }
    end
  end

  @spec repairs_for(binary(), binary(), [binary()]) :: %{binary() => map()}
  def repairs_for(_organization_id, _mission_id, []), do: %{}

  def repairs_for(organization_id, mission_id, plan_ids) do
    FleetPlanningRunRow
    |> where(
      [run],
      run.organization_id == ^organization_id and run.mission_id == ^mission_id and
        run.candidate_contact_plan_id in ^plan_ids and not is_nil(run.source_contact_plan_id)
    )
    |> select(
      [run],
      {run.candidate_contact_plan_id, run.fleet_planning_run_id, run.source_contact_plan_id,
       run.source_contact_plan_version}
    )
    |> Repo.all()
    |> Map.new(fn {candidate, run_id, source, version} ->
      {candidate, %{run_id: run_id, plan: %{id: source, version: version}}}
    end)
  end
end
