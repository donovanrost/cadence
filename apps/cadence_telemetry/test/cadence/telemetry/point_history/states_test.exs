defmodule Cadence.Telemetry.PointHistory.StatesTest do
  use ExUnit.Case, async: true

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.PointHistory.States
  alias Cadence.Telemetry.PointInfo

  @base ~U[2026-11-20 12:00:00Z]

  defp sample(at, value, opts \\ []) do
    %Sample{
      sample_id: "s-#{at}",
      mission_id: "m",
      spacecraft_id: "sc-1",
      point_id: "p",
      point_name: "p",
      engineering_value: value,
      raw_value: Keyword.get(opts, :raw, value),
      quality_state: :good,
      generation_time: Keyword.get(opts, :generation, DateTime.add(@base, at, :second)),
      receipt_time: DateTime.add(@base, Keyword.get(opts, :receipt, at), :second),
      provenance: %{}
    }
  end

  test "a boolean is a run per value change, with how many samples held it and until when" do
    samples =
      for {at, v} <- [{0, false}, {10, false}, {20, true}, {30, true}, {40, true}, {50, false}],
          do: sample(at, v)

    assert [
             %{value: false, t: t0, t_end: e0, samples: 2},
             %{value: true, samples: 3, t: t2, t_end: e2},
             %{value: false, samples: 1}
           ] = States.changes(samples, :boolean, :generation_time)

    assert t0 == @base and e0 == DateTime.add(@base, 10, :second)
    assert t2 == DateTime.add(@base, 20, :second) and e2 == DateTime.add(@base, 40, :second)
  end

  test "0 and 1, and the strings true and false, read as booleans; anything else is skipped" do
    samples = [
      sample(0, 0),
      sample(1, 1.0),
      sample(2, "false"),
      sample(3, "maybe"),
      sample(4, nil, raw: nil),
      sample(5, true)
    ]

    values = samples |> States.changes(:boolean, :generation_time) |> Enum.map(& &1.value)
    assert values == [false, true, false, true]
  end

  test "a text point lists its value changes, repeats collapse, odd bytes read as hex" do
    samples =
      for {at, v} <- [
            {0, "SAFE"},
            {5, "SAFE"},
            {10, "NOMINAL"},
            {20, <<0xFF, 0x01>>},
            {30, "SAFE"}
          ],
          do: sample(at, v)

    assert ["SAFE", "NOMINAL", "0xff01", "SAFE"] ==
             samples |> States.changes(:text, :generation_time) |> Enum.map(& &1.value)

    # A number is not text.
    assert [] == States.changes([sample(0, 42)], :text, :generation_time)
  end

  test "the receipt axis times a change by when it arrived" do
    late = sample(0, true, generation: DateTime.add(@base, -7_200, :second), receipt: 600)
    assert [%{t: t}] = States.changes([late], :boolean, :receipt_time)
    assert t == DateTime.add(@base, 600, :second)
    assert [%{t: t2}] = States.changes([late], :boolean, :generation_time)
    assert t2 == DateTime.add(@base, -7_200, :second)
  end

  test "a point's kind follows its declared data type" do
    assert PointInfo.kind(:bool) == :boolean
    for type <- [:string, :bytes, :text], do: assert(PointInfo.kind(type) == :text)
    assert PointInfo.kind(:enum) == :enum
    for type <- [:float, :uint, :int, nil], do: assert(PointInfo.kind(type) == :numeric)
    assert PointInfo.unknown().kind == :numeric
  end
end
