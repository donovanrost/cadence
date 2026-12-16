defmodule Cadence.MissionRuntime.Protocol.Contracts.UpdateScidRoutes do
  @moduledoc """
  The command control sends data (`Cadence.MissionRuntime.MissionGenerations.update_scid_routes/2`) to hand a
  mission a newer `ScidRoutesBasis`. Idempotent: the same basis again, or an older one, changes
  nothing.
  """

  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis

  @enforce_keys [:request_id, :organization_id, :mission_id, :basis]
  defstruct [:request_id, :causation_id, :organization_id, :mission_id, :basis]

  @type t :: %__MODULE__{
          request_id: binary(),
          causation_id: binary() | nil,
          organization_id: binary(),
          mission_id: binary(),
          basis: ScidRoutesBasis.t()
        }
end
