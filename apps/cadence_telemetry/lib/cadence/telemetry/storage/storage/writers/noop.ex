defmodule Cadence.Telemetry.Storage.Storage.Writers.Noop do
  @moduledoc """
  Telemetry storage writer that accepts envelopes without persisting them.
  """

  @behaviour Cadence.Telemetry.Storage.Storage.Writer

  @impl true
  def child_spec(_opts), do: nil

  @impl true
  def persist_envelopes(_envelopes, _opts), do: :ok
end
