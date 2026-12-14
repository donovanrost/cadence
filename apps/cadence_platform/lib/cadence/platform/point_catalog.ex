defmodule Cadence.Platform.PointCatalog do
  @moduledoc """
  A mission's catalog points, asked by the derived-telemetry and limit-definition configuration
  kinds (one in Management, one in Control). Reads owns the projection and implements this
  behaviour; both planes name only this port, so neither has an edge to Reads.

  Inversion (DEC-SP-4): config :cadence_platform, :derived_point_catalog
  """

  @callback list_points(String.t(), String.t(), keyword()) :: [
              %{required(:point_id) => String.t()}
            ]
end
