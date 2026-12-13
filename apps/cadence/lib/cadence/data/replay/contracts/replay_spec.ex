defmodule Cadence.Data.Replay.Contracts.ReplaySpec do
  @moduledoc """
  Exactly what a replay reads from the governed configuration: the binding set of the requested
  version and the content hash recorded when that version was activated (nil when the version
  was never activated, which Replay refuses). Control resolves both and hands them in, so Replay
  reads no management or control state of its own.
  """

  alias Cadence.Capability.Dispatch.BindingSet

  @enforce_keys [:binding_set]
  defstruct [:binding_set, :recorded_content_sha256]

  @type t :: %__MODULE__{
          binding_set: BindingSet.t(),
          recorded_content_sha256: binary() | nil
        }

  @type resolution :: {:ok, t()} | {:error, term()}
end
