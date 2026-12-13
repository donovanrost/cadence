defmodule Cadence.Platform.Missions do
  @moduledoc """
  Persistence boundary for organization-owned missions.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Platform.Missions.{Mission, MissionRow}
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Repo

  @organization_chunk 50

  @spec persist_mission(Mission.t()) :: {:ok, Mission.t()} | {:error, term()}
  def persist_mission(%Mission{} = mission) do
    with {:ok, _organization} <- Organizations.fetch_organization(mission.organization_id) do
      case Repo.insert(MissionRow.changeset(mission),
             on_conflict: :nothing,
             conflict_target: [:mission_id]
           ) do
        {:ok, %MissionRow{} = row} ->
          {:ok, MissionRow.to_domain(row)}

        {:error, %Changeset{} = changeset} ->
          {:error, changeset}
      end
    end
  end

  @spec fetch_mission(binary(), binary()) :: {:ok, Mission.t()} | {:error, term()}
  def fetch_mission(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    mission_row =
      MissionRow
      |> where(
        [mission_row],
        mission_row.organization_id == ^organization_id and mission_row.mission_id == ^mission_id
      )
      |> Repo.one()

    case mission_row do
      %MissionRow{} = row -> {:ok, MissionRow.to_domain(row)}
      nil -> {:error, :mission_not_found}
    end
  end

  @doc """
  The organization a mission belongs to, or nil when there is no such mission.

  A mission never changes organization (the database refuses it: the `missions_scope_immutable`
  trigger), so a found answer is memoized in the calling process (#687): the ingest path's
  long-lived processes (archive writers, the persistence projector, storage) ask this for every
  batch and every mission-owned row, and now pay one query per mission for their lifetime instead
  of one per call. A miss is not memoized, so a mission created later is found. The memo lives and
  dies with the process: nothing is shared across processes or nodes, so there is nothing to
  invalidate. After a dev database reset, restart the node: a long-lived process could otherwise
  keep a mission id the reseed gave to another organization.
  """
  @spec organization_id_for_mission(binary()) :: binary() | nil
  def organization_id_for_mission(mission_id) when is_binary(mission_id) do
    key = {__MODULE__, :organization_id, mission_id}

    case Process.get(key) do
      nil ->
        organization_id =
          MissionRow
          |> where([mission_row], mission_row.mission_id == ^mission_id)
          |> select([mission_row], mission_row.organization_id)
          |> Repo.one()

        if organization_id, do: Process.put(key, organization_id)
        organization_id

      organization_id ->
        organization_id
    end
  end

  @doc """
  Every mission on the platform as `{organization_id, mission_id}` (a platform-wide binding's
  blast radius, DECISIONS #90).
  """
  @spec list_all_mission_keys() :: [{binary(), binary()}]
  def list_all_mission_keys do
    MissionRow
    |> select([row], {row.organization_id, row.mission_id})
    |> Repo.all()
  end

  @spec list_missions(binary()) :: [Mission.t()]
  def list_missions(organization_id) when is_binary(organization_id) do
    MissionRow
    |> where([mission_row], mission_row.organization_id == ^organization_id)
    |> order_by([mission_row], asc: mission_row.slug)
    |> Repo.all()
    |> Enum.map(&MissionRow.to_domain/1)
  end

  @doc "Bounded mission identities for reviewing organization setting impact."
  def settings_overview(organization_id) when is_binary(organization_id) do
    query = where(MissionRow, [row], row.organization_id == ^organization_id)

    items =
      query
      |> order_by([row], asc: row.slug, asc: row.mission_id)
      |> limit(100)
      |> select([row], %{id: row.mission_id, name: row.display_name})
      |> Repo.all()

    %{total: Repo.aggregate(query, :count, :mission_id), items: items}
  end

  @doc "Mission counts per organization: `%{organization_id => count}`."
  @spec counts_by_organization([binary()]) :: %{binary() => non_neg_integer()}
  def counts_by_organization(organization_ids) do
    MissionRow
    |> where([m], m.organization_id in ^organization_ids)
    |> group_by([m], m.organization_id)
    |> select([m], {m.organization_id, count()})
    |> Repo.all()
    |> Map.new()
  end

  @doc "An organization's missions by name, as `%{id, name, slug, created_at}`."
  @spec listing(binary(), pos_integer()) :: [map()]
  def listing(organization_id, limit) do
    MissionRow
    |> where([m], m.organization_id == ^organization_id)
    |> order_by([m], asc: m.display_name)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(
      &%{id: &1.mission_id, name: &1.display_name, slug: &1.slug, created_at: &1.inserted_at}
    )
  end

  @doc "Every mission with its organization, by organization then mission slug, up to `limit`."
  @spec listing_with_organizations(pos_integer()) :: [map()]
  def listing_with_organizations(limit), do: collect_with_organizations([], nil, limit)

  # Walks organizations in slug order, a chunk at a time, so the work stays bounded by `limit`.
  defp collect_with_organizations(acc, after_id, limit) do
    case Organizations.search(nil, after_id, @organization_chunk) do
      [] ->
        acc

      organizations ->
        found = acc ++ missions_of(organizations)

        if length(found) >= limit or length(organizations) < @organization_chunk do
          Enum.take(found, limit)
        else
          collect_with_organizations(found, List.last(organizations).id, limit)
        end
    end
  end

  defp missions_of(organizations) do
    by_organization =
      MissionRow
      |> where([m], m.organization_id in ^Enum.map(organizations, & &1.id))
      |> order_by([m], asc: m.slug)
      |> Repo.all()
      |> Enum.group_by(& &1.organization_id)

    Enum.flat_map(organizations, fn o ->
      by_organization
      |> Map.get(o.id, [])
      |> Enum.map(fn m ->
        %{
          organization: %{id: o.id, name: o.name, slug: o.slug},
          mission: %{id: m.mission_id, name: m.display_name, slug: m.slug}
        }
      end)
    end)
  end

  @doc "`%{mission_id => display_name}` for the given ids."
  @spec display_names([binary()]) :: %{binary() => binary()}
  def display_names(mission_ids) do
    MissionRow
    |> where([m], m.mission_id in ^mission_ids)
    |> select([m], {m.mission_id, m.display_name})
    |> Repo.all()
    |> Map.new()
  end
end
