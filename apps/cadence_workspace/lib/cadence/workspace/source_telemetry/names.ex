defmodule Cadence.Workspace.SourceTelemetry.Names do
  @moduledoc """
  The names a source list puts beside its ids (#698), from the mission's own stores, one statement per
  kind present, never one per source. A link isn't named by an id: `nil` (the console words it from its endpoints). An id the store doesn't hold is `nil`, never the id.
  """

  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.GroundStations

  @type t :: %{optional(binary()) => %{optional(binary()) => binary() | nil}}

  @spec load(binary(), binary(), [binary()]) :: t()
  def load(organization_id, mission_id, kinds) do
    kinds |> Enum.uniq() |> Map.new(&{&1, names(&1, organization_id, mission_id)})
  end

  @spec name(t(), binary(), binary()) :: binary() | nil
  def name(names, kind, id), do: names |> Map.get(kind, %{}) |> Map.get(id)

  defp names("ground_station", org, mission),
    do:
      org
      |> GroundStations.list_ground_stations(mission)
      |> Map.new(&{&1.ground_station_id, text(&1.display_name)})

  defp names("transport", org, mission),
    do:
      org
      |> Comms.list_transports(mission)
      |> Map.new(&{&1.transport_id, text(&1.display_name)})

  defp names("source_endpoint", org, mission),
    do:
      org
      |> SourceEndpoints.list_source_endpoints(mission)
      |> Map.new(&{&1.source_endpoint_id, text(&1.display_name)})

  defp names(_kind, _org, _mission), do: %{}

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_value), do: nil
end
