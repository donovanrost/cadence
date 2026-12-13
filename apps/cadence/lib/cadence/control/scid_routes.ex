defmodule Cadence.Control.ScidRoutes do
  @moduledoc """
  Builds the `Cadence.Data.Protocol.Contracts.ScidRoutes` of a mission's source endpoints: what each
  partition may accept by frame SCID. `Cadence.Control.ScidRoutes.Reconciler` pushes the result to
  the data plane as a `ScidRoutesBasis`, so the data plane reads no management table itself.

  Three reads in all, whatever the number of endpoints or the size of any relay set: the endpoints,
  the spacecraft they and their relay sets name (bounded batches), and the managed endpoints of the
  origin craft. 500 spacecraft is the floor: never a read per craft.

  An origin craft's packets are handed to its **managed** source endpoint
  (`Ids.managed_source_endpoint_id/1`, ground's rule: never an unmanaged one, never by search); an
  origin without one, or whose managed endpoint is not a source of the active runtime generation
  (`active`), is `:unroutable`.

  An endpoint that can't be read yields routes that check nothing: a doubt refuses no frame.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Data.Protocol.Contracts.ScidRoutes
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft
  alias Cadence.Management.Spacecraft.SpacecraftStore

  @batch 1_000

  @doc """
  The routes of each of `source_endpoint_ids`, by id. `active` is the set of endpoints that are
  sources of the active runtime generation (`nil`: not restricted).
  """
  @spec build_many(binary(), binary(), [binary()], MapSet.t(binary()) | nil) ::
          %{optional(binary()) => ScidRoutes.t()}
  def build_many(organization_id, mission_id, source_endpoint_ids, active \\ nil)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(source_endpoint_ids) do
    ids = Enum.uniq(source_endpoint_ids)
    endpoints = fetch_in_batches(organization_id, mission_id, ids)

    case fetch_crafts(organization_id, mission_id, Map.values(endpoints)) do
      {:ok, crafts} ->
        managed = managed_endpoints(organization_id, mission_id, endpoints, crafts)

        Map.new(ids, fn id ->
          {id, routes(Map.get(endpoints, id), id, crafts, managed, active)}
        end)

      :error ->
        Map.new(ids, &{&1, ScidRoutes.none()})
    end
  end

  defp routes(nil, id, _crafts, _managed, _active), do: ScidRoutes.new(id, nil, nil, [])

  defp routes(endpoint, id, crafts, managed, active) do
    own = Map.get(crafts, endpoint.spacecraft_id)

    id
    |> ScidRoutes.new(
      endpoint.spacecraft_id,
      own && own.scid,
      origins(endpoint, crafts, managed)
    )
    |> restrict(active)
  end

  defp restrict(routes, nil), do: routes
  defp restrict(routes, %MapSet{} = active), do: ScidRoutes.restrict(routes, active)

  defp origins(endpoint, crafts, managed) do
    for id <- origin_ids(endpoint), %Spacecraft{} = craft <- [Map.get(crafts, id)] do
      cond do
        Spacecraft.archived?(craft) ->
          {id, craft.scid, :archived, nil}

        MapSet.member?(managed, Ids.managed_source_endpoint_id(id)) ->
          {id, craft.scid, :active, Ids.managed_source_endpoint_id(id)}

        true ->
          {id, craft.scid, :unroutable, nil}
      end
    end
  end

  defp fetch_in_batches(organization_id, mission_id, ids) do
    ids
    |> Enum.chunk_every(@batch)
    |> Enum.reduce(%{}, fn chunk, acc ->
      Map.merge(
        acc,
        SourceEndpoints.fetch_source_endpoints_by_ids(organization_id, mission_id, chunk)
      )
    end)
  end

  defp fetch_crafts(organization_id, mission_id, endpoints) do
    ids =
      endpoints
      |> Enum.flat_map(&[&1.spacecraft_id | origin_ids(&1)])
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()

    case SpacecraftStore.fetch_spacecrafts_in_batches(organization_id, mission_id, ids) do
      {:ok, crafts} -> {:ok, crafts}
      _unreadable -> :error
    end
  end

  # The managed endpoints that exist, confirmed in one read: an origin's packets go to its own.
  defp managed_endpoints(organization_id, mission_id, endpoints, crafts) do
    ids =
      for endpoint <- Map.values(endpoints),
          id <- origin_ids(endpoint),
          %Spacecraft{} = craft <- [Map.get(crafts, id)],
          not Spacecraft.archived?(craft),
          uniq: true,
          do: Ids.managed_source_endpoint_id(id)

    organization_id
    |> fetch_in_batches(mission_id, ids)
    |> Map.keys()
    |> MapSet.new()
  end

  defp origin_ids(%{relay: %{"origin_spacecraft_ids" => ids}}) when is_list(ids), do: ids
  defp origin_ids(_endpoint), do: []
end
