defmodule Cadence.MissionRuntime.Engine.PartitionOwner.StreamMarks do
  @moduledoc """
  Where a live partition is in each journal stream it processes, so a stream read again from an
  earlier offset (a rewind) is not applied twice (#1078 P5 slice E1b-2).

  A journal consumer that restarts re-reads its stream from the durable resume point (DECISIONS
  #94/#96). Until a relay, a stream had one partition, so a rewind always came with that
  partition's own recovery: fresh decoder, state from its snapshot, `semantic_replay_floor` from
  that snapshot. A relay's stream is shared: when the **origin** craft's partition recovers, the
  consumer rewinds into the relay's partition, which did not recover. Left alone, it would decode
  the rewound bytes into its live reassembly state and apply its own, already-applied, frames to
  its live semantic state a second time.

  Per stream the partition remembers where its processing ended (`end`: the evidence's end offset,
  to tell a rewind from a continuation) and what its semantic state includes (`applied`: every
  frame that starts before it, packets completed in it included: the evidence's end less the
  partial frame at its tail). An evidence starting before `end` is a rewind:

    * a partition that decodes (the relay's) starts from a fresh decoder, as a recovered one would;
    * its semantic replay floor rises to `applied`, so the outputs below it, applied before, are not
      applied again (they are still returned, as for any replay: storage is idempotent by id).

  `applied` is not the stream's **resume** offset (the start of the earliest incomplete frame or
  packet, where the decoder starts again): a frame holding a whole packet and the start of another,
  or a virtual channel complete while another is partial, has packets completed and applied after
  the resume offset, and a floor at the resume offset would apply them a second time.

  The relay's packets for another craft are still decoded and handed to that craft's partition,
  whose own snapshot floor (or its own marks) skips what it holds.

  **Live partitions only.** A replay session processes the evidence it was asked to, in whatever
  order and with whatever overlap that scope has: to it an evidence below another is not a
  rewind, and skipping would change the replay. Stream ids are an incarnation's (a journal on a
  replaced disk gets a new random id, DECISIONS #99), so a live stream's offsets only move back
  through a consumer re-reading it, which is the case this handles; and the durable resume point it
  re-reads from is frame-aligned (the earliest incomplete frame, or a snapshot's own resume
  offset), so a rewind never starts mid-frame.
  """

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.SemanticSnapshotNotifier
  alias Cadence.MissionRuntime.Protocol.TMFrameIngress

  @doc "The state to process `evidence` with: after a rewind, a fresh decoder and a raised floor."
  @spec before_decode(map(), RawEvidence.t()) :: map()
  def before_decode(state, %RawEvidence{} = evidence) do
    case live?(state) && rewound(state, evidence) do
      mark when is_map(mark) -> state |> raise_floor(evidence, mark) |> reset_decoder()
      _continuation_or_replay -> state
    end
  end

  @doc "The same for evidence a relay's partition already decoded for this one: floor only."
  @spec before_relayed(map(), RawEvidence.t()) :: map()
  def before_relayed(state, %RawEvidence{} = evidence) do
    case live?(state) && rewound(state, evidence) do
      mark when is_map(mark) -> raise_floor(state, evidence, mark)
      _continuation_or_replay -> state
    end
  end

  @doc """
  What the state includes of the evidence's stream once `decode_result` (a decode's, or a relay's
  request) is processed: its end less the partial frame at its tail; `nil` with no journal
  position.
  """
  @spec applied_through(RawEvidence.t(), map()) :: non_neg_integer() | nil
  def applied_through(%RawEvidence{} = evidence, decode_result) do
    case Map.get(decode_result, :applied_through) do
      applied when is_integer(applied) -> applied
      _none -> from_end(metadata(evidence, :journal_end_offset), decode_result)
    end
  end

  defp from_end(end_offset, decode_result) when is_integer(end_offset),
    do: end_offset - partial_frame_bytes(decode_result)

  defp from_end(_no_journal_position, _decode_result), do: nil

  defp partial_frame_bytes(%{incomplete: %{frame_bytes: bytes}}) when is_integer(bytes), do: bytes
  defp partial_frame_bytes(_decode_result), do: 0

  @doc "Records that `evidence` was processed, with what its stream's state now includes."
  @spec note(map(), RawEvidence.t(), non_neg_integer() | nil) :: map()
  def note(state, %RawEvidence{} = evidence, applied) do
    with true <- live?(state),
         stream when is_binary(stream) <- stream_id(evidence),
         end_offset when is_integer(end_offset) <- metadata(evidence, :journal_end_offset) do
      mark = %{end: end_offset, applied: applied || end_offset}
      known = marks(state)
      # A stream seen for the first time: ask to be told when its consumer settles.
      unless Map.has_key?(known, stream), do: SemanticSnapshotNotifier.subscribe_release(stream)
      Map.put(state, :stream_marks, Map.update(known, stream, mark, &advance(&1, mark)))
    else
      _no_journal_position -> state
    end
  end

  @doc """
  The stream's consumer settled: nothing of it is in flight, so the results retained for a retry
  are dropped (they are the bulky part). The marks stay: a drain or a mission stop settles a
  consumer too, and the same stream is consumed again after a restart, by this node or another,
  while this partition may be alive: it must still recognise the re-read as a rewind.
  """
  @spec settle(map(), binary()) :: map()
  def settle(state, stream) when is_binary(stream) do
    state
    |> drop(:last_relayed_results, stream)
    |> drop(:last_journal_results, stream)
  end

  @doc """
  Forgets a stream whose journal was reclaimed from the disk (its contact ended and it was drained
  and kept past its retention): its marks, its retained results, and what the semantic state tracks
  per stream (resume offsets, applied offsets, the replay floor), so a long-lived partition doesn't
  grow one entry per stream for good and its snapshot doesn't carry them. A snapshot that would
  differ is marked dirty. The stream can never be consumed again, so nothing is left to recognise.
  """
  @spec release(map(), binary()) :: map()
  def release(state, stream) when is_binary(stream) do
    tracked? =
      Map.has_key?(Map.get(state, :semantic_resume, %{}), stream) or
        Map.has_key?(Map.get(state, :semantic_applied, %{}), stream)

    state
    |> drop(:stream_marks, stream)
    |> drop(:last_relayed_results, stream)
    |> drop(:last_journal_results, stream)
    |> drop(:semantic_resume, stream)
    |> drop(:semantic_applied, stream)
    |> drop(:semantic_replay_floor, stream)
    |> then(fn released ->
      if tracked? and Map.get(released, :semantic_writer),
        do: Map.put(released, :semantic_dirty?, true),
        else: released
    end)
  end

  defp drop(state, key, stream) do
    case Map.get(state, key) do
      %{} = map -> Map.put(state, key, Map.delete(map, stream))
      _none -> state
    end
  end

  @doc "The journal stream an evidence belongs to, if it has a journal position."
  @spec stream(RawEvidence.t()) :: binary() | nil
  def stream(%RawEvidence{} = evidence), do: stream_id(evidence)

  # A replay session's clock is a replay clock.
  defp live?(%{timer_service: %{clock: %{mode: :replay}}}), do: false
  defp live?(_state), do: true

  # An evidence that starts before where the stream's processing ended.
  defp rewound(state, evidence) do
    with stream when is_binary(stream) <- stream_id(evidence),
         start when is_integer(start) <- metadata(evidence, :journal_start_offset),
         %{end: end_offset} = mark <- Map.get(marks(state), stream),
         true <- start < end_offset do
      mark
    else
      _continuation -> nil
    end
  end

  defp raise_floor(state, evidence, %{applied: applied}) do
    stream = stream_id(evidence)
    floor = Map.get(state, :semantic_replay_floor, %{})
    Map.put(state, :semantic_replay_floor, Map.update(floor, stream, applied, &max(&1, applied)))
  end

  defp reset_decoder(state) do
    {:ok, pipeline} = TMFrameIngress.init()

    %{state | tm_pipeline_state: pipeline, tm_continuity_state: %{}, tm_frame_remainder: <<>>}
  end

  # `end` follows the stream's current position (after a rewind it is the rewound one, so the
  # evidence that continues it is not taken for another rewind); `applied`, what the semantic state
  # includes, only ever moves forward.
  defp advance(old, new), do: %{end: new.end, applied: max(old.applied, new.applied)}

  defp marks(state), do: Map.get(state, :stream_marks, %{})
  defp stream_id(evidence), do: metadata(evidence, :journal_stream_id)

  defp metadata(%RawEvidence{metadata: metadata}, key) when is_map(metadata),
    do: Map.get(metadata, Atom.to_string(key), Map.get(metadata, key))

  defp metadata(_evidence, _key), do: nil
end
