defmodule Cadence.Runtime.PartitionOwner.StreamMarks do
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
  to tell a rewind from a continuation) and where it may durably resume (`resume`: the start of
  the earliest incomplete frame or packet, else `end`, what its semantic state includes). An
  evidence starting before `end` is a rewind:

    * a partition that decodes (the relay's) starts from a fresh decoder, as a recovered one would;
    * its semantic replay floor rises to `resume`, so the outputs below it, applied before, are not
      applied again (they are still returned, as for any replay: storage is idempotent by id).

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

  alias Cadence.Ingress.RawEvidence
  alias Cadence.Protocol.TMFrameIngress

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

  @doc "Records that `evidence` was processed, with the offset the partition may resume from."
  @spec note(map(), RawEvidence.t(), non_neg_integer() | nil) :: map()
  def note(state, %RawEvidence{} = evidence, resume_offset) do
    with true <- live?(state),
         stream when is_binary(stream) <- stream_id(evidence),
         end_offset when is_integer(end_offset) <- metadata(evidence, :journal_end_offset) do
      mark = %{end: end_offset, resume: resume_offset || end_offset}
      marks = Map.update(marks(state), stream, mark, &advance(&1, mark))
      Map.put(state, :stream_marks, marks)
    else
      _no_journal_position -> state
    end
  end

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

  defp raise_floor(state, evidence, %{resume: resume}) do
    stream = stream_id(evidence)
    floor = Map.get(state, :semantic_replay_floor, %{})
    Map.put(state, :semantic_replay_floor, Map.update(floor, stream, resume, &max(&1, resume)))
  end

  defp reset_decoder(state) do
    {:ok, pipeline} = TMFrameIngress.init()

    %{state | tm_pipeline_state: pipeline, tm_continuity_state: %{}, tm_frame_remainder: <<>>}
  end

  # `end` follows the stream's current position (after a rewind it is the rewound one, so the
  # evidence that continues it is not taken for another rewind); `resume`, what the semantic state
  # includes, only ever moves forward.
  defp advance(old, new), do: %{end: new.end, resume: max(old.resume, new.resume)}

  defp marks(state), do: Map.get(state, :stream_marks, %{})
  defp stream_id(evidence), do: metadata(evidence, :journal_stream_id)

  defp metadata(%RawEvidence{metadata: metadata}, key) when is_map(metadata),
    do: Map.get(metadata, Atom.to_string(key), Map.get(metadata, key))

  defp metadata(_evidence, _key), do: nil
end
