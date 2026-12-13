defmodule Cadence.Platform.SegmentArchive.Contracts.FlushTimer do
  @moduledoc """
  A flush timer tagged with a fresh ref, so a message from a timer that was cancelled or replaced
  can be told from the current one.
  """

  @type t :: {reference(), reference()} | nil

  @doc "Starts a timer; `message` builds the message to send from the timer's ref."
  @spec schedule(non_neg_integer(), (reference() -> term())) :: t()
  def schedule(delay_ms, message) when is_integer(delay_ms) and delay_ms >= 0 do
    flush_ref = make_ref()
    {Process.send_after(self(), message.(flush_ref), delay_ms), flush_ref}
  end

  @spec cancel(t()) :: nil
  def cancel(nil), do: nil

  def cancel({timer_ref, _flush_ref}) do
    _ = Process.cancel_timer(timer_ref)
    nil
  end

  @doc "Whether `flush_ref` is the ref of this timer."
  @spec current?(t(), reference()) :: boolean()
  def current?({_timer_ref, flush_ref}, flush_ref), do: true
  def current?(_timer, _flush_ref), do: false
end
