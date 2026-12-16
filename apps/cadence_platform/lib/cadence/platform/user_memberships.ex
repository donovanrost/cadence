defmodule Cadence.Platform.UserMemberships do
  @moduledoc """
  The organizations a user is an active member of, with the membership, by organization name:
  one statement joining membership and organization rows (the console session's organization
  list).
  """

  import Ecto.Query

  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.OrganizationMembershipRow
  alias Cadence.Platform.Organizations.Contracts.Organization
  alias Cadence.Platform.Organizations.OrganizationRow
  alias Cadence.Platform.Repo

  @spec for_user(binary()) :: [
          %{
            membership: OrganizationMembership.t(),
            organization: Organization.t()
          }
        ]
  def for_user(user_id) when is_binary(user_id) do
    OrganizationMembershipRow
    |> where(
      [membership_row],
      membership_row.user_id == ^user_id and
        membership_row.lifecycle_state == ^Atom.to_string(:active)
    )
    |> join(:inner, [membership_row], organization_row in OrganizationRow,
      on: membership_row.organization_id == organization_row.organization_id
    )
    |> order_by([_membership_row, organization_row], asc: organization_row.display_name)
    |> select([membership_row, organization_row], {membership_row, organization_row})
    |> Repo.all()
    |> Enum.map(fn {membership_row, organization_row} ->
      %{
        membership: OrganizationMembershipRow.to_domain(membership_row),
        organization: OrganizationRow.to_domain(organization_row)
      }
    end)
  end
end
