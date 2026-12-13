defmodule Cadence.Management.Spacecraft.Contracts.ScidSharing do
  @moduledoc """
  Which other missions of the organization fly a SCID through a shared provider account, asked by
  the same-SCID HOLD. Control owns the provider bindings and implements this behaviour.

  Inversion (DEC-SP-4): config :cadence_management, :scid_sharing
  """

  @callback shared_many(String.t(), String.t(), [non_neg_integer()]) :: %{
              non_neg_integer() => [map()]
            }
end
