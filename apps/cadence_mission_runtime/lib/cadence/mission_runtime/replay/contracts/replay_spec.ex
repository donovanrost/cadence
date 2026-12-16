defmodule Cadence.MissionRuntime.Replay.Contracts.ReplaySpec do
  @moduledoc """
  Exactly what a replay reads from the governed configuration: the binding set of the requested
  version and the content hash recorded when that version was activated (nil when the version
  was never activated, which Replay refuses). Control resolves both and hands them in, so Replay
  reads no management or control state of its own.

  `scid_routes` is the routes of the mission's source endpoints as control builds them now (the
  basis the live runtime is pushed): a replay of a relay's stream checks frames by SCID and hands the
  origin craft's packets over, as live does. `nil` checks nothing.
  """

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis

  @enforce_keys [:binding_set]
  defstruct [:binding_set, :recorded_content_sha256, :scid_routes]

  @type t :: %__MODULE__{
          binding_set: BindingSet.t(),
          recorded_content_sha256: binary() | nil,
          scid_routes: ScidRoutesBasis.t() | nil
        }

  @type resolution :: {:ok, t()} | {:error, term()}
end
