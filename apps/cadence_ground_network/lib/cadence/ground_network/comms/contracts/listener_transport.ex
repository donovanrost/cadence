defmodule Cadence.GroundNetwork.Comms.Contracts.ListenerTransport do
  @moduledoc """
  The current active version of a delivery binding's transport, as the inbound listener's
  authorization reads it: where the binding came from, the mission provider it belongs to and its
  configuration document.
  """

  @type t :: %__MODULE__{
          origin: binary(),
          mission_provider_id: binary() | nil,
          configuration: term()
        }

  @enforce_keys [:origin, :mission_provider_id, :configuration]
  defstruct @enforce_keys
end
