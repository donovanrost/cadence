defmodule Cadence.Management.FleetDirectory do
  @moduledoc """
  The fleet directory (ADR-026 section 4): the spacecraft and source endpoint identity every area
  needs, read-only and batched.

  Fleet publishes it as the refs of `Contracts` and as the Postgres views
  `management.fleet_spacecraft_directory` and `management.fleet_source_endpoint_directory`, which
  are the only reads another area's code may make across the fleet's tables (a screen query joins
  them in its one statement). A caller that needs identity (name, SCID, archived or not, which
  spacecraft an endpoint belongs to) asks here, in one call for many ids; one that needs the
  spacecraft's configuration or the endpoint's relay and metadata asks `Spacecraft` or
  `SourceEndpoints`.

  Every function is scoped to an organization and mission. `fetch_*` with a mission only is for
  callers that hold a realized contact with no organization on it.
  """

  import Ecto.Query

  alias Cadence.Management.FleetDirectory.Contracts.SourceEndpointRef
  alias Cadence.Management.FleetDirectory.Contracts.SpacecraftRef
  alias Cadence.Management.FleetDirectory.SourceEndpointView
  alias Cadence.Management.FleetDirectory.SpacecraftView
  alias Cadence.Platform.Repo

  @batch 1_000

  @doc """
  A mission's spacecraft by id; archived ones only with `include_archived: true`.
  """
  @spec spacecraft(binary(), binary(), keyword()) :: [SpacecraftRef.t()]
  def spacecraft(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    SpacecraftView
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> then(fn query ->
      if Keyword.get(opts, :include_archived, false),
        do: query,
        else: where(query, [row], row.lifecycle_state == "active")
    end)
    |> order_by([row], asc: row.spacecraft_id)
    |> Repo.all()
    |> Enum.map(&SpacecraftView.to_ref/1)
  end

  @doc "One spacecraft of a mission, archived or not."
  @spec fetch_spacecraft(binary(), binary(), binary()) ::
          {:ok, SpacecraftRef.t()} | {:error, :spacecraft_not_found}
  def fetch_spacecraft(organization_id, mission_id, spacecraft_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(spacecraft_id) do
    SpacecraftView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_id == ^spacecraft_id
    )
    |> one_spacecraft()
  end

  @doc "`fetch_spacecraft/3` for a caller that knows the mission but not the organization."
  @spec fetch_spacecraft(binary(), binary()) ::
          {:ok, SpacecraftRef.t()} | {:error, :spacecraft_not_found}
  def fetch_spacecraft(mission_id, spacecraft_id)
      when is_binary(mission_id) and is_binary(spacecraft_id) do
    SpacecraftView
    |> where([row], row.mission_id == ^mission_id and row.spacecraft_id == ^spacecraft_id)
    |> one_spacecraft()
  end

  defp one_spacecraft(query) do
    case Repo.one(query) do
      nil -> {:error, :spacecraft_not_found}
      %SpacecraftView{} = row -> {:ok, SpacecraftView.to_ref(row)}
    end
  end

  @doc """
  Any number of named spacecraft of a mission, keyed by id, read in batches of #{@batch}. Ids that
  aren't the mission's are absent. `{:error, :batch_bounds_exceeded}` if an id is not a non-empty
  string.
  """
  @spec spacecraft_by_ids(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => SpacecraftRef.t()}} | {:error, :batch_bounds_exceeded}
  def spacecraft_by_ids(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    if Enum.all?(spacecraft_ids, &(is_binary(&1) and &1 != "")) do
      refs =
        spacecraft_ids
        |> Enum.uniq()
        |> Enum.chunk_every(@batch)
        |> Enum.flat_map(fn ids ->
          SpacecraftView
          |> where(
            [row],
            row.organization_id == ^organization_id and row.mission_id == ^mission_id and
              row.spacecraft_id in ^ids
          )
          |> Repo.all()
        end)
        |> Map.new(&{&1.spacecraft_id, SpacecraftView.to_ref(&1)})

      {:ok, refs}
    else
      {:error, :batch_bounds_exceeded}
    end
  end

  @doc "The mission's spacecraft that hold any of `scids`, keyed by SCID (archived ones keep theirs)."
  @spec spacecraft_by_scids(binary(), binary(), [non_neg_integer()]) ::
          %{optional(non_neg_integer()) => SpacecraftRef.t()}
  def spacecraft_by_scids(_organization_id, _mission_id, []), do: %{}

  def spacecraft_by_scids(organization_id, mission_id, scids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(scids) do
    scids
    |> Enum.uniq()
    |> Enum.chunk_every(@batch)
    |> Enum.flat_map(fn chunk ->
      SpacecraftView
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.scid in ^chunk
      )
      |> Repo.all()
    end)
    |> Map.new(&{&1.scid, SpacecraftView.to_ref(&1)})
  end

  @doc "A mission's source endpoints, by id."
  @spec source_endpoints(binary(), binary()) :: [SourceEndpointRef.t()]
  def source_endpoints(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    SourceEndpointView
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> order_by([row], asc: row.id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointView.to_ref/1)
  end

  @doc "One source endpoint of a mission."
  @spec fetch_source_endpoint(binary(), binary(), binary()) ::
          {:ok, SourceEndpointRef.t()} | {:error, :source_endpoint_not_found}
  def fetch_source_endpoint(organization_id, mission_id, id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(id) do
    SourceEndpointView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and row.id == ^id
    )
    |> one_endpoint()
  end

  @doc "`fetch_source_endpoint/3` for a caller that knows the mission but not the organization."
  @spec fetch_source_endpoint(binary(), binary()) ::
          {:ok, SourceEndpointRef.t()} | {:error, :source_endpoint_not_found}
  def fetch_source_endpoint(mission_id, id) when is_binary(mission_id) and is_binary(id) do
    SourceEndpointView
    |> where([row], row.mission_id == ^mission_id and row.id == ^id)
    |> one_endpoint()
  end

  defp one_endpoint(query) do
    case Repo.one(query) do
      nil -> {:error, :source_endpoint_not_found}
      %SourceEndpointView{} = row -> {:ok, SourceEndpointView.to_ref(row)}
    end
  end

  @doc "The ids among `ids` that exist as the mission's source endpoints (one query)."
  @spec existing_source_endpoint_ids(binary(), [binary()]) :: [binary()]
  def existing_source_endpoint_ids(mission_id, ids) when is_binary(mission_id) and is_list(ids) do
    SourceEndpointView
    |> where([row], row.mission_id == ^mission_id and row.id in ^ids)
    |> select([row], row.id)
    |> Repo.all()
  end

  @doc "The named source endpoints of a mission, keyed by id; unknown ids are absent."
  @spec source_endpoints_by_ids(binary(), binary(), [binary()]) ::
          %{optional(binary()) => SourceEndpointRef.t()}
  def source_endpoints_by_ids(_organization_id, _mission_id, []), do: %{}

  def source_endpoints_by_ids(organization_id, mission_id, ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(ids) do
    ids
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      SourceEndpointView
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.id in ^chunk
      )
      |> Repo.all()
    end)
    |> Map.new(&{&1.id, SourceEndpointView.to_ref(&1)})
  end

  @doc """
  The source endpoints of the named spacecraft, grouped by spacecraft id in endpoint-id order; a
  spacecraft with none is absent.
  """
  @spec source_endpoints_by_spacecraft(binary(), binary(), [binary()]) ::
          %{optional(binary()) => [SourceEndpointRef.t()]}
  def source_endpoints_by_spacecraft(_organization_id, _mission_id, []), do: %{}

  def source_endpoints_by_spacecraft(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    SourceEndpointView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_id in ^spacecraft_ids
    )
    |> order_by([row], asc: row.id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointView.to_ref/1)
    |> Enum.group_by(& &1.spacecraft_id)
  end

  @doc """
  The spacecraft each endpoint belongs to, in one read: `%{source_endpoint_id => spacecraft_id}`.
  An unknown endpoint, or one with no spacecraft, is absent.
  """
  @spec spacecraft_ids_of_source_endpoints(binary(), binary(), [binary()]) ::
          %{optional(binary()) => binary()}
  def spacecraft_ids_of_source_endpoints(organization_id, mission_id, ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(ids) do
    organization_id
    |> source_endpoints_by_ids(mission_id, ids)
    |> Enum.flat_map(fn
      {id, %SourceEndpointRef{spacecraft_id: spacecraft_id}} when is_binary(spacecraft_id) ->
        [{id, spacecraft_id}]

      _no_spacecraft ->
        []
    end)
    |> Map.new()
  end

  @doc "The mission's source endpoints that carry any of `scids`, grouped by SCID."
  @spec source_endpoints_by_scids(binary(), binary(), [non_neg_integer()]) ::
          %{optional(non_neg_integer()) => [SourceEndpointRef.t()]}
  def source_endpoints_by_scids(_organization_id, _mission_id, []), do: %{}

  def source_endpoints_by_scids(organization_id, mission_id, scids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(scids) do
    SourceEndpointView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.scid in ^Enum.uniq(scids)
    )
    |> order_by([row], asc: row.id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointView.to_ref/1)
    |> Enum.group_by(& &1.scid)
  end
end
