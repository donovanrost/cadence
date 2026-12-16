defmodule Cadence.MissionRuntime.Engine.PartitionOwner.StreamMarksTest do
  @moduledoc """
  #1078 P5 slice E1b-2: a stream read again from an earlier offset (a rewind) must not be applied
  twice by a partition that did not recover. An evidence that continues the stream is not a rewind,
  and after a rewind the evidence that continues it is not another one.
  """
  use ExUnit.Case, async: true

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.PartitionOwner.StreamMarks

  defp evidence(start, finish, stream \\ "stream-1") do
    RawEvidence.new(%{
      mission_id: "m",
      raw: <<1, 2>>,
      receipt_time: ~U[2026-11-28 12:00:00Z],
      metadata: %{
        "journal_stream_id" => stream,
        "journal_start_offset" => start,
        "journal_end_offset" => finish
      }
    })
  end

  defp state(extra \\ %{}) do
    Map.merge(
      %{
        semantic_replay_floor: %{},
        tm_pipeline_state: :live,
        tm_continuity_state: %{live: true},
        tm_frame_remainder: <<1, 2, 3>>
      },
      extra
    )
  end

  test "a continuation keeps the decoder and the floor" do
    s = state() |> StreamMarks.note(evidence(0, 10), 10)

    assert StreamMarks.before_decode(s, evidence(10, 20)) == s
    assert StreamMarks.before_relayed(s, evidence(10, 20)) == s
  end

  test "an evidence before where processing ended is a rewind: fresh decoder, floor at the resume point" do
    s = state() |> StreamMarks.note(evidence(0, 20), 16)

    rewound = StreamMarks.before_decode(s, evidence(4, 14))

    assert rewound.semantic_replay_floor == %{"stream-1" => 16}
    assert rewound.tm_continuity_state == %{}
    assert rewound.tm_frame_remainder == <<>>
    refute rewound.tm_pipeline_state == :live
  end

  test "a partition that doesn't decode takes the floor only" do
    s = state() |> StreamMarks.note(evidence(0, 20), 20)
    rewound = StreamMarks.before_relayed(s, evidence(0, 10))

    assert rewound.semantic_replay_floor == %{"stream-1" => 20}
    assert rewound.tm_pipeline_state == :live
    assert rewound.tm_frame_remainder == <<1, 2, 3>>
  end

  test "the evidence that continues a rewound stream is not another rewind" do
    s = state() |> StreamMarks.note(evidence(0, 20), 20)
    s = s |> StreamMarks.before_decode(evidence(0, 6)) |> StreamMarks.note(evidence(0, 6), 0)

    # The tail of the same re-cut: it starts where the head ended.
    assert StreamMarks.before_decode(s, evidence(6, 20)) == s
  end

  test "what the semantic state includes only moves forward" do
    s =
      state()
      |> StreamMarks.note(evidence(0, 20), 20)
      |> StreamMarks.note(evidence(0, 6), 0)

    assert StreamMarks.before_decode(s, evidence(0, 4)).semantic_replay_floor ==
             %{"stream-1" => 20}
  end

  test "a replay session's partition never skips or resets: it processes the scope it was given" do
    replay = %{timer_service: %{clock: %{mode: :replay}}}
    s = state(replay) |> StreamMarks.note(evidence(0, 20), 20)

    # Nothing is noted, so nothing can look like a rewind, whatever the order of the scope.
    assert s == state(replay)
    assert StreamMarks.before_decode(s, evidence(0, 10)) == s
    assert StreamMarks.before_relayed(s, evidence(0, 10)) == s

    # A live clock still notes and detects.
    live =
      state(%{timer_service: %{clock: %{mode: :live}}}) |> StreamMarks.note(evidence(0, 20), 20)

    refute StreamMarks.before_decode(live, evidence(0, 10)) == live
  end

  test "another stream, or no journal position, is never a rewind" do
    s = state() |> StreamMarks.note(evidence(0, 20), 20)

    assert StreamMarks.before_decode(s, evidence(0, 10, "stream-2")) == s

    unpositioned =
      RawEvidence.new(%{mission_id: "m", raw: <<1>>, receipt_time: ~U[2026-11-28 12:00:00Z]})

    assert StreamMarks.before_decode(s, unpositioned) == s
    assert StreamMarks.note(s, unpositioned, 5) == s
  end
end
