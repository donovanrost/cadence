defmodule Cadence.History.Observations do
  @moduledoc """
  The telemetry samples of a pass, as plain specs (the writer turns them into the product's
  `Sample` and `ObservationEnvelope`).

  Tiers (`telemetry.*` in the profile): a focus spacecraft (the first `focus_scids`) is sampled every
  `focus_recent_interval_s` for the last `focus_recent_days` and every `focus_old_interval_s` before
  that; every other spacecraft has one sample per point per pass at mid-pass. Excursion samples (the
  ones limit events and episodes point at) are always present. Values are a deterministic smooth
  function of time with hashed noise, so a series reads as a series.
  """

  alias Cadence.History.{AlarmRows, Context, Hash, Profile}

  @doc "Sample specs of one pass (empty for a missed pass)."
  @spec pass_samples(Profile.t(), Context.t(), map(), map() | nil) :: [map()]
  def pass_samples(%Profile{}, %Context{}, %{actual_aos: nil}, _excursion), do: []

  def pass_samples(%Profile{} = profile, %Context{} = ctx, pass, excursion) do
    focus? = pass.craft < Profile.get(profile, ["telemetry", "focus_scids"])
    recent_from = profile.days - Profile.get(profile, ["telemetry", "focus_recent_days"])

    times =
      cond do
        focus? and pass.day >= recent_from ->
          series(pass, Profile.get(profile, ["telemetry", "focus_recent_interval_s"]))

        focus? ->
          series(pass, Profile.get(profile, ["telemetry", "focus_old_interval_s"]))

        true ->
          [
            NaiveDateTime.add(
              pass.actual_aos,
              div(NaiveDateTime.diff(pass.actual_los, pass.actual_aos), 2),
              :second
            )
          ]
      end

    regular =
      for at <- times, point <- ctx.points, at != nil do
        spec(profile, ctx, pass, point, at, value(profile, pass, point, at), nil)
      end

    regular ++ excursion_samples(profile, pass, excursion)
  end

  defp series(pass, interval) do
    span = NaiveDateTime.diff(pass.actual_los, pass.actual_aos)

    for s <- 0..div(span - 1, interval),
        do: NaiveDateTime.add(pass.actual_aos, s * interval, :second)
  end

  defp excursion_samples(_profile, _pass, nil), do: []

  defp excursion_samples(profile, pass, ex) do
    [{:violation, ex.violates_at, ex.value}, {:return, ex.returns_at, ex.green_value}]
    |> Enum.map(fn {which, at, value} ->
      spec(profile, nil, pass, ex.point, at, value, AlarmRows.sample_id(profile, ex, which))
    end)
  end

  defp spec(profile, _ctx, pass, point, at, value, sample_id) do
    %{
      craft: pass.craft,
      pass_key: pass.key,
      point: point,
      at: at,
      value: value,
      sample_id:
        sample_id ||
          Hash.id("sample", profile.seed, [pass.key, point["id"], NaiveDateTime.to_iso8601(at)]),
      receipt_delay_ms: 1000 + Hash.below(profile.seed, [:latency, pass.key, point["id"]], 2000)
    }
  end

  # Counters climb; everything else is a slow wave with noise. Integer types stay integers.
  defp value(profile, pass, point, at) do
    t = NaiveDateTime.diff(at, ~N[2026-01-01 00:00:00])
    phase = Hash.below(profile.seed, [:phase, pass.craft, point["id"]], 6283) / 1000
    noise = Hash.unit(profile.seed, [:noise, pass.key, point["id"], t]) - 0.5

    cond do
      point["id"] == "HK.sc_mode" ->
        1

      point["data_type"] in ["uint", "int"] and counter?(point) ->
        rem(div(t, 10), 4)

      point["data_type"] in ["uint", "int"] ->
        round(50 + 40 * :math.sin(t / 5400 + phase) + noise * 4)

      true ->
        Float.round(20.0 + 15.0 * :math.sin(t / 5400 + phase) + noise, 3)
    end
  end

  defp counter?(point), do: String.contains?(point["name"], ["count", "counter", "uptime"])
end
