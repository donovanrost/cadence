defmodule Cadence.Management.Spacecraft.Contracts.SpacecraftTraffic do
  @moduledoc """
  Which spacecraft have had traffic or still hold passes, asked by the spacecraft archive HOLD.
  Control owns the contact and telemetry history and implements this behaviour.

  Inversion (DEC-SP-4): config :cadence_management, :spacecraft_traffic
  """

  @callback with_traffic(String.t(), String.t(), [String.t()]) :: MapSet.t()
  @callback archive_blockers(String.t(), String.t(), [String.t()]) :: %{String.t() => map()}
end
