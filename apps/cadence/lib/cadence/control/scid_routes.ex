defmodule Cadence.Control.ScidRoutes do
  @moduledoc """
  Builds an endpoint's `Cadence.Data.Protocol.Contracts.ScidRoutes` (#1078 P5 slice E1b): what its partition may
  accept by frame SCID. Two reads in all, whatever the size of the relay set: the endpoint, and the
  spacecraft it and its relay set name (bounded batches). The runtime calls it through
  `config :cadence, :scid_routes` (`module:`, `refresh_ms:`), so the data plane reads no
  management table itself.

  An origin craft's packets are handed to its **managed** source endpoint
  (`Ids.managed_source_endpoint_id/1`, ground's rule: never an unmanaged one, never by search); one
  more read confirms which exist, and an origin without one is `:unroutable`.

  An endpoint that can't be read yields routes that check nothing: a doubt refuses no frame.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Data.Protocol.Contracts.ScidRoutes
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft
  alias Cadence.Management.Spacecraft.SpacecraftStore

  @spec build(binary(), binary(), binary()) :: ScidRoutes.t()
  def build(organization_id, mission_id, source_endpoint_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(source_endpoint_id) do
    with {:ok, endpoint} <-
           SourceEndpoints.fetch_source_endpoint(organization_id, mission_id, source_endpoint_id),
         origin_ids = origin_ids(endpoint),
         {:ok, crafts} <-
           SpacecraftStore.fetch_spacecrafts_in_batches(
             organization_id,
             mission_id,
             Enum.uniq(Enum.filter([endpoint.spacecraft_id | origin_ids], &is_binary/1))
           ) do
      own = Map.get(crafts, endpoint.spacecraft_id)

      origins = origins(origin_ids, crafts)

      ScidRoutes.new(
        source_endpoint_id,
        endpoint.spacecraft_id,
        own && own.scid,
        with_endpoints(origins, organization_id, mission_id)
      )
    else
      _unreadable -> ScidRoutes.none()
    end
  end

  defp origins(ids, crafts) do
    for id <- ids, %Spacecraft{} = craft <- [Map.get(crafts, id)] do
      {id, craft.scid, if(Spacecraft.archived?(craft), do: :archived, else: :active)}
    end
  end

  # The managed endpoint of each active origin, confirmed in one read; none is `:unroutable`. (That
  # the endpoint is a source of the ACTIVE runtime generation is the runtime's to say: the
  # partition asks its admission, `ScidRoutesCache`.)
  defp with_endpoints([], _organization_id, _mission_id), do: []

  defp with_endpoints(origins, organization_id, mission_id) do
    managed = for {id, _scid, :active} <- origins, do: Ids.managed_source_endpoint_id(id)
    existing = SourceEndpoints.fetch_source_endpoints_by_ids(organization_id, mission_id, managed)

    Enum.map(origins, fn
      {id, scid, :active} ->
        endpoint = Ids.managed_source_endpoint_id(id)

        if Map.has_key?(existing, endpoint),
          do: {id, scid, :active, endpoint},
          else: {id, scid, :unroutable, nil}

      {id, scid, state} ->
        {id, scid, state, nil}
    end)
  end

  defp origin_ids(%{relay: %{"origin_spacecraft_ids" => ids}}) when is_list(ids), do: ids
  defp origin_ids(_endpoint), do: []
end
