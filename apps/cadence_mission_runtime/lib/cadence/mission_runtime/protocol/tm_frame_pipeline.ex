defmodule Cadence.MissionRuntime.Protocol.TMFramePipeline do
  @moduledoc """
  Thin adapter over the extracted TM frame codec and reassembly kernel.

  This is intentionally narrower than a full runtime integration. It gives the
  new application a pure, reusable surface for decoding packet-carrying TM
  frames without importing the legacy channel-service process topology.
  """

  alias CCSDS.Core.SDUOctets
  alias CCSDS.SDLP.TM.{FrameCodec, Reassembly}
  alias CCSDS.SpacePacket
  alias CCSDS.SpacePacket.Codec, as: SpacePacketCodec

  @type state :: term()

  @spec init(keyword()) :: {:ok, state()}
  def init(opts \\ []) when is_list(opts) do
    opts
    |> Keyword.put_new(:default_sdu_type, :space_packet)
    |> Reassembly.init()
  end

  @spec stats(state()) :: map()
  def stats(state), do: Reassembly.stats(state)

  @doc """
  The frames each buffered partial packet came from, as `{scid, vcid, frame_seq}` (the resume
  point after an incomplete packet, `TMFrameIngress.resume_offset/3`). Reads the reassembly's
  buffers, which record their source frames.
  """
  @spec pending_source_frames(map()) :: [{non_neg_integer(), non_neg_integer(), term()}]
  def pending_source_frames(%{packet_buffers_by_channel: buffers}) do
    for {_key, entry} <- buffers, seq <- entry.source_frames, do: {entry.scid, entry.vcid, seq}
  end

  def pending_source_frames(_state), do: []

  @spec decode_sdu_octets(binary(), keyword(), state(), map()) ::
          {:ok, [SDUOctets.t()], binary(), state()} | {:error, term(), state()}
  def decode_sdu_octets(frame_bytes, codec_opts, state, ctx \\ %{})
      when is_binary(frame_bytes) and is_list(codec_opts) and is_map(ctx) do
    with {:ok, sdu_octets, _frame_infos, _anomalies, rest, next_state} <-
           decode_sdu_octets_detailed(frame_bytes, codec_opts, state, ctx) do
      {:ok, sdu_octets, rest, next_state}
    end
  end

  @spec decode_sdu_octets_detailed(binary(), keyword(), state(), map()) ::
          {:ok, [SDUOctets.t()], [map()], [map()], binary(), state()} | {:error, term(), state()}
  def decode_sdu_octets_detailed(frame_bytes, codec_opts, state, ctx \\ %{})
      when is_binary(frame_bytes) and is_list(codec_opts) and is_map(ctx) do
    with {:ok, sdu_octets, frame_infos, anomalies, rest, next_state, _scid_check} <-
           decode_sdu_octets_checked(frame_bytes, codec_opts, state, ctx) do
      {:ok, sdu_octets, frame_infos, anomalies, rest, next_state}
    end
  end

  @typedoc """
  The frame-SCID cross-check's tally for one decode call (DECISIONS #102): `frames` passed the
  codec's integrity checks, `refused` counts those whose SCID wasn't `expected_scid`, by SCID.
  Nil when the context names no expected SCID.
  """
  @type scid_check ::
          %{expected_scid: non_neg_integer(), frames: non_neg_integer(), refused: map()} | nil

  @doc """
  `decode_sdu_octets_detailed/4` plus the frame-SCID cross-check (DECISIONS #102). With
  `ctx.expected_scid` (the pass's one spacecraft), a frame whose header SCID differs is refused
  AFTER the codec's integrity checks (FECF where configured, version, length: a corrupt frame is
  dropped there, never counted as another craft) and BEFORE reassembly: no SDU, no kept frame.
  One `:scid_mismatch` anomaly per observed SCID per call, located at its first frame.
  """
  @spec decode_sdu_octets_checked(binary(), keyword(), state(), map()) ::
          {:ok, [SDUOctets.t()], [map()], [map()], binary(), state(), scid_check()}
          | {:error, term(), state()}
  def decode_sdu_octets_checked(frame_bytes, codec_opts, state, ctx \\ %{})
      when is_binary(frame_bytes) and is_list(codec_opts) and is_map(ctx) do
    with {:ok, frame_infos, decode_anomalies, rest} <-
           FrameCodec.decode_detailed(frame_bytes, codec_opts) do
      {expected, context} = Map.pop(ctx, :expected_scid)
      {router, context} = Map.pop(context, :scid_router)

      context =
        context
        |> Map.put_new(:direction, :downlink)
        |> Map.put_new(:sdu_kind_hint, :space_packet)

      {kept, mismatch_anomalies, scid_check} = check_scids(frame_infos, expected, router)

      with {:ok, sdu_octets, kept_frames, anomalies, rest, next_state} <-
             reduce_frames(kept, decode_anomalies ++ mismatch_anomalies, rest, state, context) do
        {:ok, sdu_octets, kept_frames, anomalies, rest, next_state, scid_check}
      end
    end
  end

  # A router (`ctx.scid_router`, the source endpoint's `RelayIndex`, #1078 E1b) decides each frame:
  # its own craft's and a relayed origin craft's frames are kept; any other SCID is refused as a
  # `:scid_mismatch`, and an archived origin craft's as `:relay_origin_archived`. Both are the
  # frames' own anomaly, one per observed SCID per call, so a misconfigured SCID is counted.
  defp check_scids(frame_infos, expected, router) when is_function(router, 1) do
    {kept, refused} =
      Enum.split_with(frame_infos, &kept_verdict?(router.(&1.frame.scid)))

    anomalies =
      refused
      |> Enum.group_by(& &1.frame.scid)
      |> Enum.sort_by(fn {scid, _frames} -> scid end)
      |> Enum.map(fn {scid, [first | _] = frames} ->
        refusal_anomaly(router.(scid), scid, first, length(frames), expected)
      end)

    check = %{
      expected_scid: expected,
      frames: length(frame_infos),
      refused: Map.new(anomalies, &{&1.scid, &1.metadata.frames})
    }

    {kept, anomalies, check}
  end

  defp check_scids(frame_infos, expected, _no_router) when is_integer(expected) do
    {kept, refused} = Enum.split_with(frame_infos, &(&1.frame.scid == expected))

    anomalies =
      refused
      |> Enum.group_by(& &1.frame.scid)
      |> Enum.sort_by(fn {scid, _frames} -> scid end)
      |> Enum.map(fn {scid, [first | _] = frames} ->
        %{
          anomaly_kind: :scid_mismatch,
          scid: scid,
          vcid: first.frame.vcid,
          map_id: first.frame.map_id,
          frame_seq: first.frame.frame_seq,
          raw_frame_offset_bytes: first.raw_frame_offset_bytes,
          raw_frame_length_bytes: first.raw_frame_length_bytes,
          metadata: %{expected_scid: expected, frames: length(frames)}
        }
      end)

    check = %{
      expected_scid: expected,
      frames: length(frame_infos),
      refused: Map.new(anomalies, &{&1.scid, &1.metadata.frames})
    }

    {kept, anomalies, check}
  end

  defp check_scids(frame_infos, _no_expected, _no_router), do: {frame_infos, [], nil}

  defp kept_verdict?(:direct), do: true
  defp kept_verdict?({:relayed, _craft}), do: true
  defp kept_verdict?(_refused), do: false

  defp refusal_anomaly(verdict, scid, first, frames, expected) do
    {kind, extra} =
      case verdict do
        {:archived, craft} -> {:relay_origin_archived, %{origin_spacecraft_id: craft}}
        {:unroutable, craft} -> {:relay_origin_unroutable, %{origin_spacecraft_id: craft}}
        _mismatch -> {:scid_mismatch, %{}}
      end

    %{
      anomaly_kind: kind,
      scid: scid,
      vcid: first.frame.vcid,
      map_id: first.frame.map_id,
      frame_seq: first.frame.frame_seq,
      raw_frame_offset_bytes: first.raw_frame_offset_bytes,
      raw_frame_length_bytes: first.raw_frame_length_bytes,
      metadata: Map.merge(%{expected_scid: expected, frames: frames}, extra)
    }
  end

  @spec decode_space_packets(binary(), keyword(), state(), map()) ::
          {:ok, [binary()], binary(), state()} | {:error, term(), state()}
  def decode_space_packets(frame_bytes, codec_opts, state, ctx \\ %{}) do
    with {:ok, sdu_octets, rest, next_state} <-
           decode_sdu_octets(frame_bytes, codec_opts, state, ctx) do
      packets =
        sdu_octets
        |> Enum.filter(&(&1.sdu_kind_hint == :space_packet))
        |> Enum.map(& &1.octets)
        |> Enum.reject(&idle_space_packet?/1)

      {:ok, packets, rest, next_state}
    end
  end

  # `ctx.frame_timestamp` (optional, `raw_frame_offset_bytes -> DateTime | nil`) stamps each
  # frame with its own time before reassembly, so a packet takes the time of the frame that
  # completed it rather than one time for the whole decode call.
  defp reduce_frames(frame_infos, decode_anomalies, rest, state, %{frame_timestamp: stamp} = ctx)
       when is_function(stamp, 1) do
    frame_infos
    |> Enum.map(fn frame_info ->
      case stamp.(frame_info.raw_frame_offset_bytes) do
        %DateTime{} = time -> %{frame_info | frame: %{frame_info.frame | timestamp: time}}
        nil -> frame_info
      end
    end)
    |> reduce_frames(decode_anomalies, rest, state, Map.delete(ctx, :frame_timestamp))
  end

  defp reduce_frames(frame_infos, decode_anomalies, rest, state, ctx) do
    frame_infos
    |> Enum.reduce({[], [], Enum.reverse(decode_anomalies), state}, fn frame_info,
                                                                       {acc_sdu_octets,
                                                                        kept_frames, anomalies,
                                                                        current_state} ->
      case Reassembly.ingest_detailed(located_frame(frame_info), ctx, current_state) do
        {:ok, sdu_octets, reassembly_anomalies, next_state} ->
          {Enum.reverse(sdu_octets, acc_sdu_octets), [frame_info | kept_frames],
           reassembly_anomalies
           |> locate_anomalies(frame_info)
           |> Enum.reverse(anomalies), next_state}

        {:error, reason, reassembly_anomalies, next_state} ->
          error_anomaly = %{
            anomaly_kind: :frame_reassembly_error,
            scid: frame_info.frame.scid,
            vcid: frame_info.frame.vcid,
            map_id: frame_info.frame.map_id,
            frame_seq: frame_info.frame.frame_seq,
            raw_frame_offset_bytes: frame_info.raw_frame_offset_bytes,
            raw_frame_length_bytes: frame_info.raw_frame_length_bytes,
            metadata: %{reason: reason, frame_meta: frame_info.frame.meta}
          }

          located_anomalies = locate_anomalies(reassembly_anomalies, frame_info)

          {acc_sdu_octets, kept_frames,
           [error_anomaly | Enum.reverse(located_anomalies, anomalies)], next_state}
      end
    end)
    |> then(fn {sdu_octets, kept_frames, anomalies, next_state} ->
      {:ok, Enum.reverse(sdu_octets), Enum.reverse(kept_frames), Enum.reverse(anomalies), rest,
       next_state}
    end)
  end

  # Reassembly builds an SDU's meta from the frame that completes it, so the completing frame's
  # position within this decode call reaches the SDU (meta.raw_frame_offset_bytes): a packet's
  # stable archive id is keyed on it (#71 follow-up), and with its length, the receipt time of its
  # last byte keys its replay-safe effect ids (#99). Only reassembly sees them.
  defp located_frame(frame_info) do
    frame = frame_info.frame

    %{
      frame
      | meta:
          (frame.meta || %{})
          |> Map.put(:raw_frame_offset_bytes, frame_info.raw_frame_offset_bytes)
          |> Map.put(:raw_frame_length_bytes, frame_info.raw_frame_length_bytes)
    }
  end

  defp locate_anomalies(anomalies, frame_info) do
    Enum.map(anomalies, fn anomaly ->
      anomaly
      |> Map.put_new(:scid, frame_info.frame.scid)
      |> Map.put_new(:vcid, frame_info.frame.vcid)
      |> Map.put_new(:map_id, frame_info.frame.map_id)
      |> Map.put_new(:frame_seq, frame_info.frame.frame_seq)
      |> Map.put(:raw_frame_offset_bytes, frame_info.raw_frame_offset_bytes)
      |> Map.put(:raw_frame_length_bytes, frame_info.raw_frame_length_bytes)
    end)
  end

  defp idle_space_packet?(encoded_packet) do
    case SpacePacketCodec.decode(encoded_packet) do
      {:ok, packet} -> SpacePacket.idle?(packet)
      {:error, _reason} -> false
    end
  end
end
