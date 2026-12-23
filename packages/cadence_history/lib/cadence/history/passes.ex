defmodule Cadence.History.Passes do
  @moduledoc """
  The pass schedule: the spine every other row hangs on.

  One pass per spacecraft per window (`contacts.per_craft_per_day` windows a day), placed by a hash of
  the spacecraft and the window, jittered the way the simulator's pass model jitters offers, with an
  outcome drawn from the profile's mix. The source is a hash model, so a fixture world needs no
  simulator; the aged build may supply the simulator's own offers instead through `generate/3`'s
  `:source` option.
  """

  alias Cadence.History.{Hash, Profile}

  @type pass :: %{
          key: binary(),
          craft: non_neg_integer(),
          day: non_neg_integer(),
          window: non_neg_integer(),
          planned_aos: NaiveDateTime.t(),
          planned_los: NaiveDateTime.t(),
          actual_aos: NaiveDateTime.t() | nil,
          actual_los: NaiveDateTime.t() | nil,
          outcome: :realized | :partial | :missed,
          station: non_neg_integer(),
          moved: boolean()
        }

  @doc """
  The passes of one spacecraft on one day (a zero-based day of the history window starting at `anchor`).
  """
  @spec day_passes(
          Profile.t(),
          NaiveDateTime.t(),
          non_neg_integer(),
          non_neg_integer(),
          pos_integer()
        ) ::
          [pass()]
  def day_passes(%Profile{} = profile, anchor, craft, day, stations) do
    per_day = Profile.get(profile, ["contacts", "per_craft_per_day"])
    window = div(86_400, per_day)
    length = Profile.get(profile, ["contacts", "pass_seconds"])
    jitter = Profile.get(profile, ["contacts", "aos_jitter_seconds"])
    day_start = NaiveDateTime.add(anchor, day * 86_400, :second)

    for w <- 0..(per_day - 1) do
      slack = window - length - 2 * jitter - 600
      offset = 300 + jitter + Hash.below(profile.seed, [:offset, craft, day, w], slack)
      planned_aos = NaiveDateTime.add(day_start, w * window + offset, :second)
      planned_los = NaiveDateTime.add(planned_aos, length, :second)
      outcome = outcome(profile, craft, day, w)

      {actual_aos, actual_los} =
        actual(profile, outcome, planned_aos, planned_los, jitter, [craft, day, w])

      %{
        key: Hash.id("pass", profile.seed, [craft, day, w]),
        craft: craft,
        day: day,
        window: w,
        planned_aos: planned_aos,
        planned_los: planned_los,
        actual_aos: actual_aos,
        actual_los: actual_los,
        outcome: outcome,
        station: Hash.below(profile.seed, [:station, craft, day, w], stations),
        moved:
          Hash.unit(profile.seed, [:moved, craft, day, w]) <
            Profile.get(profile, ["contacts", "provider_changes"])
      }
    end
  end

  defp outcome(profile, craft, day, window) do
    mix = Profile.get(profile, ["contacts", "outcome"])

    weights = %{realized: mix["realized"], partial: mix["partial"], missed: mix["missed"]}
    Hash.pick(weights, Hash.unit(profile.seed, [:outcome, craft, day, window]))
  end

  defp actual(_profile, :missed, _aos, _los, _jitter, _key), do: {nil, nil}

  defp actual(profile, outcome, aos, los, jitter, key) do
    a = Hash.below(profile.seed, [:aos | key], 2 * jitter + 1) - jitter
    l = Hash.below(profile.seed, [:los | key], 2 * jitter + 1) - jitter
    actual_aos = NaiveDateTime.add(aos, a, :second)
    flown_los = NaiveDateTime.add(los, l, :second)

    actual_los =
      if outcome == :partial,
        do:
          NaiveDateTime.add(
            actual_aos,
            div(NaiveDateTime.diff(flown_los, actual_aos), 2),
            :second
          ),
        else: flown_los

    {actual_aos, actual_los}
  end
end
