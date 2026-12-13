defmodule Cadence.Data.IngressJournal do
  @moduledoc """
  The data plane's boundary for the ingress journal's disk: the pressure thresholds the journal
  reclaims by, and the emergency free-space floor.

  The journal itself (entries, evidence, identity, the file system) is internal to the runtime.
  Control reads the disk through `Cadence.Data.Contacts.journal_volume/1`.
  """

  alias Cadence.Data.IngressJournal.Volume

  @doc "The disk thresholds in percent, and `emergency_free_bytes` (nil: no floor)."
  @spec thresholds() :: map()
  def thresholds, do: Volume.thresholds()

  @doc "Whether a reading is short enough of free space to count as an emergency (the floor)."
  @spec low_on_free?(map(), map()) :: boolean()
  def low_on_free?(reading, thresholds), do: Volume.low_on_free?(reading, thresholds)
end
