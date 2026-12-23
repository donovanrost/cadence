defmodule Cadence.Commanding.CommandEndpoints do
  @moduledoc """
  For Compose's per-target endpoint picker (DECISIONS #41): how each
  spacecraft's uplink endpoint resolves from its routes, and the endpoints an
  operator could choose instead (an explicit choice is an audited override).
  """

  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.GroundNetwork.Comms

  @doc """
  Every command endpoint of one spacecraft is its own queue lane, the managed one among them:
  the lane keys (the source endpoint ids), without repeats.
  """
  @spec lanes(binary(), binary(), binary()) :: [binary()]
  def lanes(organization_id, mission_id, spacecraft_id) do
    organization_id
    |> SourceEndpoints.list_source_endpoints(mission_id, spacecraft_id: spacecraft_id)
    |> Enum.map(& &1.source_endpoint_id)
    |> Kernel.++([SourceEndpoints.managed_source_endpoint_id(spacecraft_id)])
    |> Enum.uniq()
  end

  @spec for_spacecraft(binary(), binary(), [binary()]) :: [map()]
  def for_spacecraft(organization_id, mission_id, spacecraft_ids) do
    endpoints =
      organization_id
      |> SourceEndpoints.list_source_endpoints(mission_id)
      |> Enum.group_by(& &1.spacecraft_id)

    organization_id
    |> Comms.annotate_uplink(
      mission_id,
      Enum.map(spacecraft_ids, &%{spacecraft_id: &1, source_endpoint_id: nil})
    )
    |> Enum.map(fn target ->
      managed = SourceEndpoints.managed_source_endpoint_id(target.spacecraft_id)

      %{
        spacecraft_id: target.spacecraft_id,
        resolved_source_endpoint_id: Map.get(target, :source_endpoint_id),
        failure: Map.get(target, :failure),
        routes: routes(target),
        endpoints:
          endpoints
          |> Map.get(target.spacecraft_id, [])
          |> Enum.map(
            &%{
              id: &1.source_endpoint_id,
              name: &1.display_name,
              scid: &1.scid,
              managed: &1.source_endpoint_id == managed
            }
          )
      }
    end)
  end

  defp routes(%{resolution: %{routes: routes}}), do: routes
  defp routes(target), do: Map.get(target, :failure_detail, [])
end
