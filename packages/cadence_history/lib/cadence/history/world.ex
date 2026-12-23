defmodule Cadence.History.World do
  @moduledoc """
  One day of the aged world: every table's rows and the telemetry samples, for all spacecraft.

  Pure and deterministic: `day/3` of the same profile, context and day gives the same rows. The
  window is `context.anchor` (a UTC midnight) for `profile.days` days and ends at
  `context.history_end`; a pass that would end after it belongs to the live window and is not written.
  """

  alias Cadence.History.{
    AlarmRows,
    ChangeRows,
    CommandRows,
    ConfigRows,
    ContactRows,
    Context,
    Observations,
    Passes,
    PlanningRows,
    Profile,
    ProviderEventRows
  }

  @type day_rows :: %{tables: %{binary() => [map()]}, samples: [map()]}

  @doc "All rows and samples of one zero-based day."
  @spec day(Profile.t(), Context.t(), non_neg_integer()) :: day_rows()
  def day(%Profile{} = profile, %Context{} = ctx, day) do
    passes = day_passes(profile, ctx, day)
    excursions = Map.new(passes, &{&1.key, AlarmRows.excursion(profile, ctx, &1)})
    open = open_episodes(profile, ctx, day, excursions)

    per_pass =
      Enum.flat_map(passes, fn pass ->
        [
          ContactRows.rows(profile, ctx, pass),
          ChangeRows.rows(profile, ctx, pass),
          ProviderEventRows.rows(profile, ctx, pass)
        ]
      end)

    alarm =
      for {key, ex} <- excursions,
          ex != nil,
          do: AlarmRows.rows(profile, ctx, ex, MapSet.member?(open, key))

    tables =
      [CommandRows.day(profile, ctx, day)]
      |> Kernel.++(per_pass)
      |> Kernel.++(alarm)
      |> Kernel.++([PlanningRows.day(profile, ctx, day, passes)])
      |> Kernel.++([ConfigRows.day(profile, ctx, day, ConfigRows.schedule(profile, ctx))])
      |> merge()

    samples =
      Enum.flat_map(passes, &Observations.pass_samples(profile, ctx, &1, excursions[&1.key]))

    %{tables: tables, samples: samples}
  end

  @doc "Concatenates per-table row lists of several maps."
  @spec merge([%{binary() => [map()]}]) :: %{binary() => [map()]}
  def merge(maps) do
    Enum.reduce(maps, %{}, fn map, acc -> Map.merge(acc, map, fn _t, a, b -> a ++ b end) end)
  end

  defp day_passes(profile, ctx, day) do
    stations = length(ctx.stations)

    for craft <- 0..(length(ctx.spacecraft) - 1),
        pass <- Passes.day_passes(profile, ctx.anchor, craft, day, stations),
        NaiveDateTime.compare(pass.planned_los, ctx.history_end) == :lt,
        do: pass
  end

  # The newest `open_alarms` episodes of the last 24 hours before the end of history stay open. The
  # window is rolling, not the last calendar day, so a history that ends just after UTC midnight
  # still leaves them open (BUG-MS2-4). The window can span two days, so the neighbouring day's
  # excursions are ranked with this day's, and each day keeps only its own.
  defp open_episodes(profile, ctx, day, excursions) do
    if day >= profile.days - 2 do
      count = Profile.get(profile, ["commands", "residual", "open_alarms"])
      since = NaiveDateTime.add(ctx.history_end, -86_400, :second)
      neighbour = if day == profile.days - 1, do: day - 1, else: day + 1

      (Map.to_list(excursions) ++ neighbour_excursions(profile, ctx, neighbour))
      |> Enum.filter(fn {_k, ex} ->
        ex != nil and ex.episode? and NaiveDateTime.compare(ex.violates_at, since) != :lt
      end)
      |> Enum.sort_by(fn {_k, ex} -> ex.violates_at end, {:desc, NaiveDateTime})
      |> Enum.take(count)
      |> MapSet.new(&elem(&1, 0))
      |> MapSet.intersection(MapSet.new(Map.keys(excursions)))
    else
      MapSet.new()
    end
  end

  defp neighbour_excursions(_profile, _ctx, day) when day < 0, do: []

  defp neighbour_excursions(profile, ctx, day) do
    for pass <- day_passes(profile, ctx, day),
        do: {pass.key, AlarmRows.excursion(profile, ctx, pass)}
  end
end
