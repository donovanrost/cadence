defmodule Cadence.Reads.LimitBands do
  @moduledoc """
  The limit bands of a point over a window, from the monitoring rules in force over time (#1127).

  The runtime's alarm limits are the compiled plan's monitoring entries, one plan per mission-model
  revision, and which revision a craft runs changes with the activation generations. So the bands of
  a window are: the generations in force over it (`GenerationReceipts.timeline/5`, split exactly at
  each `applied_at`: a generation is in force at `t` when `applied_at <= t`), the revision each
  craft runs in each (`FleetSnapshot.revisions_of_fleets/4`), that revision's entries for the
  point's parameter resolved for the craft (`MonitoringPlan.resolve/2`: its own entry over the
  mission's; one turned off shows nothing), and the bands of their rules (`Bands`). Consecutive
  intervals with the same bands join, so a generation that leaves the rule alone doesn't split the
  chart and a rule change shows as a band change at that instant.

  **A fixed number of statements** however many points, rules, spacecraft or generations: the
  timeline, the revisions of its fleets, and the plans of the revisions not already cached
  (`RevisionPlans`), plus the point catalog read the console's point reads already make.

  What it doesn't draw it says: each interval carries `unrepresented` (rules a threshold line can't
  draw) and `contexts` (the names of rule sets that apply only while another parameter matches), and
  a generation that isn't a fleet has no per-craft revision, so no band (`reasons`).
  """

  alias Cadence.Control.ActivationGenerations
  alias Cadence.Management.Catalog.FleetSnapshot
  alias Cadence.Reads.LimitBands.Bands
  alias Cadence.Reads.PointCatalog
  alias Cadence.Reads.RevisionPlans
  alias Cadence.Semantics.MonitoringPlan

  @max_generations 200
  @default_window_s 24 * 3600

  @type interval :: %{
          from: DateTime.t(),
          to: DateTime.t() | nil,
          revision_id: binary(),
          limit_set_name: binary(),
          scope: :spacecraft | :mission,
          policy_id: binary() | nil,
          thresholds: map(),
          rule_ids: [binary()],
          unrepresented: non_neg_integer(),
          contexts: [binary()]
        }

  @doc """
  The bands of `point_id` over `opts[:from_time]`..`opts[:to_time]` (default the last 24 h), for
  `opts[:spacecraft_id]` or, without it, for the mission-wide entries of every revision in force.
  Returns `%{intervals, reasons, truncated?}`.
  """
  @spec load(binary(), binary(), binary(), keyword()) :: %{
          intervals: [interval()],
          reasons: [atom()],
          truncated?: boolean()
        }
  def load(organization_id, mission_id, point_id, opts \\ []) do
    to = Keyword.get(opts, :to_time) || DateTime.utc_now()
    from = Keyword.get(opts, :from_time) || DateTime.add(to, -@default_window_s, :second)
    craft = Keyword.get(opts, :spacecraft_id)

    {timeline, truncated?} =
      ActivationGenerations.receipt_timeline(
        organization_id,
        mission_id,
        from,
        to,
        @max_generations
      )

    shas = for {_at, sha} <- timeline, is_binary(sha), uniq: true, do: sha
    revisions = revisions(organization_id, mission_id, shas, craft)

    plans =
      organization_id
      |> RevisionPlans.monitoring(
        mission_id,
        revisions |> Map.values() |> List.flatten() |> Enum.uniq()
      )
      |> Map.new(fn {revision_id, %{by_parameter: by_parameter}} ->
        {revision_id, by_parameter}
      end)

    parameter = parameter_id(organization_id, mission_id, point_id)

    segments = segments(timeline, to)

    intervals =
      segments
      |> Enum.flat_map(&segment_intervals(&1, revisions, plans, parameter, craft))
      |> merge()

    %{
      intervals: intervals,
      reasons: reasons(timeline, segments),
      truncated?: truncated?
    }
  end

  # `[{from, to | nil, fleet_sha | nil}]`: each generation until the next one's `applied_at`.
  defp segments(timeline, _to) do
    timeline
    |> Enum.zip(Enum.drop(timeline, 1) ++ [nil])
    |> Enum.map(fn {{applied_at, sha}, next} ->
      {applied_at, next && elem(next, 0), sha}
    end)
  end

  defp revisions(_org, _mission, [], _craft), do: %{}

  defp revisions(org, mission, shas, nil),
    do: FleetSnapshot.distinct_revisions(org, mission, shas)

  defp revisions(org, mission, shas, craft) do
    org
    |> FleetSnapshot.revisions_of_fleets(mission, shas, craft)
    |> Map.new(fn {sha, by_craft} ->
      {sha, by_craft |> Map.values() |> Enum.reject(&is_nil/1)}
    end)
  end

  defp segment_intervals({_from, _to, nil}, _revisions, _plans, _parameter, _craft), do: []

  defp segment_intervals({from, to, sha}, revisions, plans, parameter, craft) do
    for revision_id <- Map.get(revisions, sha, []),
        entries = plans |> Map.get(revision_id, %{}) |> Map.get(parameter, []),
        interval <- entry_intervals(entries, craft, revision_id) do
      Map.merge(interval, %{from: from, to: to, revision_id: revision_id})
    end
  end

  defp entry_intervals(entries, craft, _revision_id) do
    entries
    |> MonitoringPlan.resolve(craft)
    |> Enum.reject(& &1.disabled)
    |> Enum.flat_map(&plan_intervals/1)
  end

  # One interval for the policy's default rules, and one per named context (conditional).
  defp plan_intervals(%MonitoringPlan{} = plan) do
    scope = if plan.scope == :spacecraft, do: :spacecraft, else: :mission
    names = for context <- plan.contexts, name = get(context, :name), is_binary(name), do: name

    default =
      plan.default_rules
      |> Bands.of_rules()
      |> Map.merge(%{
        limit_set_name: "DEFAULT",
        scope: scope,
        policy_id: plan.policy_id,
        contexts: names
      })

    contexts =
      for context <- plan.contexts, name = get(context, :name), is_binary(name) do
        context
        |> get(:rules)
        |> List.wrap()
        |> Bands.of_rules()
        |> Map.merge(%{
          limit_set_name: name,
          scope: scope,
          policy_id: plan.policy_id,
          contexts: []
        })
      end

    Enum.filter([default | contexts], &drawn?/1)
  end

  # An interval with nothing to say (no line, nothing undrawable) is left out.
  defp drawn?(%{thresholds: thresholds, unrepresented: unrepresented}),
    do: thresholds != %{} or unrepresented > 0

  # Consecutive intervals of the same set whose bands are equal become one, whatever revision.
  defp merge(intervals) do
    intervals
    |> Enum.group_by(&identity/1)
    |> Enum.flat_map(fn {_identity, group} -> join(Enum.sort_by(group, & &1.from, DateTime)) end)
    |> Enum.sort_by(&{DateTime.to_unix(&1.from, :microsecond), &1.limit_set_name})
  end

  defp identity(interval),
    do:
      {interval.limit_set_name, interval.scope, interval.policy_id, interval.thresholds,
       interval.rule_ids, interval.unrepresented, interval.contexts}

  defp join([first | rest]) do
    {done, last} =
      Enum.reduce(rest, {[], first}, fn next, {done, current} ->
        if current.to == next.from,
          do: {done, %{current | to: next.to}},
          else: {[current | done], next}
      end)

    Enum.reverse([last | done])
  end

  defp reasons(timeline, segments) do
    cond do
      timeline == [] ->
        [:no_generation_in_force]

      Enum.any?(segments, &match?({_from, _to, nil}, &1)) ->
        [:generation_without_per_craft_revisions]

      true ->
        []
    end
  end

  defp parameter_id(organization_id, mission_id, point_id) do
    organization_id
    |> PointCatalog.list_points(mission_id)
    |> PointCatalog.resolve(point_id)
    |> case do
      %{parameter_id: parameter} when is_binary(parameter) -> parameter
      _unresolved -> point_id
    end
  end

  defp get(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
end
