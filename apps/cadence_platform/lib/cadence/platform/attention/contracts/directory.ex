defmodule Cadence.Platform.Attention.Contracts.Directory do
  @moduledoc """
  Names spacecraft for the load and for sources: in one call per use, archived craft included.

    * `names/3`: id to `%{id, name, scid}`, for a source's own objects.
    * `members/3`: id to the member the console shows for a craft in the queue (`id`, `name`, `scid`
      and the craft's fleet facts `plane`, `stale`, `last_received_at`, `violating_points`; the facts
      are `nil` for a craft outside the fleet). Only craft that exist are in the answer.

  A stand-in for the fleet directory (ADR-026 section 4): S6 repoints the registration
  (`config :cadence_platform, :attention_directory`) at it. Attention itself knows no fleet.

  Inversion (DEC-SP-4): config :cadence_platform, :attention_directory
  """

  @callback names(org :: binary(), mission :: binary(), ids :: [binary()]) ::
              %{binary() => %{id: binary(), name: String.t() | nil, scid: term()}}
  @callback members(org :: binary(), mission :: binary(), ids :: [binary()]) ::
              %{binary() => map()}
end
