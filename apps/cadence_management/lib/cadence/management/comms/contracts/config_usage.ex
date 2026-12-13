defmodule Cadence.Management.Comms.Contracts.ConfigUsage do
  @moduledoc """
  What still uses a mission's transport or ground station, asked by the comms configuration kinds
  so archiving one is refused while anything does. Control knows the uses (routes, booked passes,
  open contacts) and implements this behaviour.

  Inversion (DEC-SP-4): config :cadence_management, :config_users
  """

  @callback transport_uses(String.t(), String.t(), String.t(), keyword()) :: map()
  @callback station_uses(String.t(), String.t(), String.t(), keyword()) :: map()
  @callback in_use?(map()) :: boolean()
end
