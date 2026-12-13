defmodule Cadence.Platform.Organizations do
  @moduledoc """
  Persistence boundary for organizations.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Platform.Organizations.Contracts.Organization
  alias Cadence.Platform.Organizations.OrganizationRow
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
end
