defmodule Cadence.Platform.SegmentArchive do
  @moduledoc """
  The segment object store both filesystem archives share: one immutable file per segment,
  `<mission>/<YYYY-MM-DD>/<segment_id>.bin`, holding `%{version: 1, entries: [map]}`.

  The store never looks inside an entry; each archive encodes and decodes its own payload.
  Publication is `Cadence.Platform.DurableFile.write_new/2`, so storing the same bytes under the
  same key again is idempotent (and syncs the directory), and different bytes are a collision.

  The archive writers' flush timer lives here too (`schedule_flush/2`), because it touches the
  process and so is not a value for `Contracts`.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.DurableFile

  require Logger

  @type object_key :: binary()
  @type error ::
          {:archive_segment_identity_collision, Path.t()}
          | {:archive_segment_write_failed, Path.t(), term()}
          | {:archive_segment_read_failed, Path.t(), term()}
          | {:archive_segment_decode_failed, Path.t()}

  @doc "A new segment id with the archive's `prefix`."
  @spec new_id(binary()) :: binary()
  def new_id(prefix) when is_binary(prefix), do: Ids.new(prefix)

  @doc "The object key of a segment: mission, receipt day, segment id."
  @spec object_key(binary(), Date.t() | DateTime.t(), binary()) :: object_key()
  def object_key(mission_id, %DateTime{} = receipt_time, segment_id),
    do: object_key(mission_id, DateTime.to_date(receipt_time), segment_id)

  def object_key(mission_id, %Date{} = receipt_date, segment_id),
    do: Path.join([mission_id, Date.to_iso8601(receipt_date), "#{segment_id}.bin"])

  @doc "Writes the segment object; `{:ok, object_key, size_bytes}`."
  @spec store(Path.t(), binary(), Date.t() | DateTime.t(), binary(), [map()]) ::
          {:ok, object_key(), non_neg_integer()} | {:error, error()}
  def store(base_path, mission_id, receipt_day, segment_id, entries) when is_list(entries) do
    object_key = object_key(mission_id, receipt_day, segment_id)
    absolute_path = Path.join(base_path, object_key)
    payload = :erlang.term_to_binary(%{version: 1, entries: entries}, compressed: 6)

    case DurableFile.write_new(absolute_path, payload) do
      :ok ->
        {:ok, object_key, byte_size(payload)}

      {:error, {:immutable_file_collision, path}} ->
        {:error, {:archive_segment_identity_collision, path}}

      {:error, reason} ->
        {:error, {:archive_segment_write_failed, absolute_path, reason}}
    end
  end

  @doc "Reads a segment object's entries."
  @spec load(Path.t(), object_key()) :: {:ok, [map()]} | {:error, error()}
  def load(base_path, object_key) when is_binary(object_key) do
    absolute_path = Path.join(base_path, object_key)

    with {:ok, payload} <- File.read(absolute_path),
         %{version: 1, entries: entries} <- :erlang.binary_to_term(payload),
         true <- is_list(entries) do
      {:ok, entries}
    else
      {:error, reason} -> {:error, {:archive_segment_read_failed, absolute_path, reason}}
      _other -> {:error, {:archive_segment_decode_failed, absolute_path}}
    end
  end

  @doc "Removes one object; a file already gone is fine."
  @spec remove(Path.t(), object_key()) :: :ok | {:error, File.posix()}
  def remove(base_path, object_key) do
    case File.rm(Path.join(base_path, object_key)) do
      :ok -> :ok
      {:error, :enoent} -> :ok
      {:error, _reason} = error -> error
    end
  end

  @doc "Whether the object is on disk. Without a base path (an index-only caller) it is assumed."
  @spec present?(Path.t() | nil, object_key()) :: boolean()
  def present?(nil, _object_key), do: true
  def present?(base_path, object_key), do: File.regular?(Path.join(base_path, object_key))

  @doc """
  Removes objects (retention): a failure other than "already gone" is logged with `label`, not
  raised. With `prune_directories: true`, a day directory the removal left empty goes too (`rmdir`
  refuses one with anything in it).
  """
  @spec remove_many(Path.t(), [object_key()], binary(), keyword()) :: :ok
  def remove_many(base_path, object_keys, label, opts \\ []) do
    Enum.each(object_keys, fn key ->
      case remove(base_path, key) do
        :ok ->
          :ok

        {:error, reason} ->
          Logger.warning("#{label}: could not remove #{key}: #{inspect(reason)}")
      end
    end)

    if Keyword.get(opts, :prune_directories, false) do
      object_keys
      |> Enum.map(&Path.dirname/1)
      |> Enum.uniq()
      |> Enum.each(&File.rmdir(Path.join(base_path, &1)))
    end

    :ok
  end

  @typedoc "A scheduled flush: the timer and the ref its message carries, or nil when none is set."
  @type flush_timer :: {reference(), reference()} | nil

  @doc """
  Starts a flush timer tagged with a fresh ref, so a message from a timer that was cancelled or
  replaced can be told from the current one. `message` builds the message to send from the ref.
  """
  @spec schedule_flush(non_neg_integer(), (reference() -> term())) :: flush_timer()
  def schedule_flush(delay_ms, message) when is_integer(delay_ms) and delay_ms >= 0 do
    flush_ref = make_ref()
    {Process.send_after(self(), message.(flush_ref), delay_ms), flush_ref}
  end

  @doc "Cancels a flush timer (no-op for nil)."
  @spec cancel_flush(flush_timer()) :: nil
  def cancel_flush(nil), do: nil

  def cancel_flush({timer_ref, _flush_ref}) do
    _ = Process.cancel_timer(timer_ref)
    nil
  end

  @doc "Whether `flush_ref` is the ref of this flush timer."
  @spec current_flush?(flush_timer(), reference()) :: boolean()
  def current_flush?({_timer_ref, flush_ref}, flush_ref), do: true
  def current_flush?(_timer, _flush_ref), do: false
end
