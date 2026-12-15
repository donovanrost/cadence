defmodule Cadence.Platform.Attention.Contracts.Directory do
  @moduledoc """
  Names spacecraft for sources: id to `%{id, name, scid}`, in one call, archived craft included.

  A stand-in for the fleet directory (ADR-026 section 4): S6 repoints the registration
  (`config :cadence_platform, :attention_directory`) at it. Attention itself knows no fleet.

  Inversion (DEC-SP-4): config :cadence_platform, :attention_directory
  """

  @callback names(org :: binary(), mission :: binary(), ids :: [binary()]) ::
              %{binary() => %{id: binary(), name: String.t() | nil, scid: term()}}
end
