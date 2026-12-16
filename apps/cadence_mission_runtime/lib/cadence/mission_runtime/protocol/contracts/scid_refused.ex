defmodule Cadence.MissionRuntime.Protocol.Contracts.ScidRefused do
  @moduledoc """
  Observation: a source endpoint's partition refused a batch of frames on their SCID. A stale SCID
  shows as a refusal, so control reads the craft again and pushes a newer `ScidRoutesBasis`. At most
  one per partition every few seconds, so a genuinely foreign frame stream does not make control
  read on every batch.
  """

  @enforce_keys [:organization_id, :mission_id, :source_endpoint_id, :observed_at]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          organization_id: binary() | nil,
          mission_id: binary(),
          source_endpoint_id: binary(),
          observed_at: DateTime.t()
        }
end
