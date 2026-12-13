defmodule Cadence.Platform.Organizations do
  @moduledoc """
  Persistence boundary for organizations.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Platform.Organizations.{Organization, OrganizationRow}
  alias Cadence.Platform.Repo

  @spec persist_organization(Organization.t()) :: {:ok, Organization.t()} | {:error, term()}
  def persist_organization(%Organization{} = organization) do
    case Repo.insert(OrganizationRow.changeset(organization),
           on_conflict: :nothing,
           conflict_target: [:organization_id]
         ) do
      {:ok, %OrganizationRow{} = row} ->
        {:ok, OrganizationRow.to_domain(row)}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  @spec fetch_organization(binary()) :: {:ok, Organization.t()} | {:error, term()}
  def fetch_organization(organization_id) when is_binary(organization_id) do
    case Repo.get(OrganizationRow, organization_id) do
      %OrganizationRow{} = row -> {:ok, OrganizationRow.to_domain(row)}
      nil -> {:error, :organization_not_found}
    end
  end

  @spec fetch_organization_by_slug(binary()) ::
          {:ok, Organization.t()} | {:error, :organization_not_found}
  def fetch_organization_by_slug(slug) when is_binary(slug) do
    case Repo.get_by(OrganizationRow, slug: slug) do
      %OrganizationRow{} = row -> {:ok, OrganizationRow.to_domain(row)}
      nil -> {:error, :organization_not_found}
    end
  end

  @doc "Inserts a newly generated organization without suppressing a conflicting identity."
  def create_organization(%Organization{} = organization) do
    case Repo.insert(OrganizationRow.changeset(organization)) do
      {:ok, row} -> {:ok, OrganizationRow.to_domain(row)}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @spec list_organizations() :: [Organization.t()]
  def list_organizations do
    OrganizationRow
    |> order_by([organization_row], asc: organization_row.slug)
    |> Repo.all()
    |> Enum.map(&OrganizationRow.to_domain/1)
  end

  @doc "Organizations by slug after `after_id`, optionally matching `q` in name or slug."
  @spec search(binary() | nil, binary() | nil, pos_integer()) :: [map()]
  def search(q, after_id, limit) do
    OrganizationRow
    |> matching(q)
    |> after_organization(after_id)
    |> order_by([o], asc: o.slug, asc: o.organization_id)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&listing/1)
  end

  @doc "One organization as `%{id, name, slug, created_at}`, or nil."
  @spec fetch_listing(binary()) :: map() | nil
  def fetch_listing(organization_id) do
    case Repo.get(OrganizationRow, organization_id) do
      nil -> nil
      row -> listing(row)
    end
  end

  @doc "The organizations with the given ids, by display name."
  @spec list_organizations_by_ids([binary()]) :: [Organization.t()]
  def list_organizations_by_ids(ids) do
    OrganizationRow
    |> where([o], o.organization_id in ^ids)
    |> order_by([o], asc: o.display_name)
    |> Repo.all()
    |> Enum.map(&OrganizationRow.to_domain/1)
  end

  @doc "`%{organization_id => display_name}` for the given ids."
  @spec display_names([binary()]) :: %{binary() => binary()}
  def display_names(ids) do
    OrganizationRow
    |> where([o], o.organization_id in ^ids)
    |> select([o], {o.organization_id, o.display_name})
    |> Repo.all()
    |> Map.new()
  end

  @doc "`%{organization_id => %{id, slug, name}}` for the given ids."
  @spec summaries([binary()]) :: %{binary() => %{id: binary(), slug: binary(), name: binary()}}
  def summaries(ids) do
    OrganizationRow
    |> where([o], o.organization_id in ^ids)
    |> select(
      [o],
      {o.organization_id, %{id: o.organization_id, slug: o.slug, name: o.display_name}}
    )
    |> Repo.all()
    |> Map.new()
  end

  @spec slug_taken?(binary()) :: boolean()
  def slug_taken?(slug), do: Repo.exists?(where(OrganizationRow, [o], o.slug == ^slug))

  defp listing(row),
    do: %{
      id: row.organization_id,
      name: row.display_name,
      slug: row.slug,
      created_at: row.inserted_at
    }

  defp matching(query, q) when is_binary(q) and q != "" do
    pattern = "%" <> String.replace(String.trim(q), ~w(% _ \\), &("\\" <> &1)) <> "%"
    where(query, [o], ilike(o.display_name, ^pattern) or ilike(o.slug, ^pattern))
  end

  defp matching(query, _q), do: query

  defp after_organization(query, id) when is_binary(id) do
    case Repo.get(OrganizationRow, id) do
      nil ->
        query

      last ->
        where(
          query,
          [o],
          o.slug > ^last.slug or
            (o.slug == ^last.slug and o.organization_id > ^last.organization_id)
        )
    end
  end

  defp after_organization(query, _id), do: query
end
