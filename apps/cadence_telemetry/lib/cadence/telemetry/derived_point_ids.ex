defmodule Cadence.Telemetry.DerivedPointIds do
  @moduledoc """
  A mission's catalog points, asked by the derived-telemetry and limit-definition configuration
  kinds (authoring and orchestration features). The point catalog (`Cadence.Telemetry.PointCatalog`,
  a read feature that builds on Fleet's and Models' reads) implements this behaviour; the two kinds
  name only this port, so neither references a read feature (the role rule, ADR-026 section 3).

  Inversion (DEC-SP-4): config :cadence_telemetry, :derived_point_catalog
  """

  @callback list_points(String.t(), String.t(), keyword()) :: [
              %{required(:point_id) => String.t()}
            ]

  @doc """
  The point ids of a mission's catalog, from the registered implementation; empty when none is
  registered. The two kinds that validate against the catalog ask this, so neither names Reads.
  """
  @spec point_ids(String.t(), String.t()) :: MapSet.t(String.t())
  def point_ids(organization_id, mission_id) do
    case Application.get_env(:cadence_telemetry, :derived_point_catalog) do
      nil ->
        MapSet.new()

      catalog ->
        organization_id |> catalog.list_points(mission_id) |> MapSet.new(& &1.point_id)
    end
  end
end
