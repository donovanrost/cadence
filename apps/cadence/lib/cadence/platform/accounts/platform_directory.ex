defmodule Cadence.Platform.Accounts.PlatformDirectory do
  @moduledoc """
  Cross-organization queries over the identity context's own rows (people, memberships,
  invitations) for the platform admin area (console L7); organizations, missions and service
  identities are read through their own features. No authorization here: callers (`Cadence.Platform.Administration.Console*`) admit
  a platform administrator in admin mode first.
  """

  import Ecto.Query

  alias Cadence.Platform.Accounts.{OrganizationInvitationRow, OrganizationMembershipRow, UserRow}
  alias Cadence.Platform.Repo

  @doc """
  `%{user_id => display_name | nil}` for any of `user_ids`, in any organization: display name
  only, never the email (#470). Platform-admin reads only, through
  `Administration.PlatformNames`, which checks `Administration.Access` first.
  """
  @spec display_names([binary()]) :: %{binary() => binary() | nil}
  def display_names([]), do: %{}

  def display_names(user_ids) when is_list(user_ids) do
    UserRow
    |> where([u], u.user_id in ^Enum.uniq(user_ids))
    |> select([u], {u.user_id, u.display_name})
    |> Repo.all()
    |> Map.new(fn {id, name} -> {id, if(is_binary(name) and name != "", do: name)} end)
  end

  @doc "Active members per organization: `%{organization_id => count}`."
  def member_counts(ids) do
    OrganizationMembershipRow
    |> join(:inner, [m], u in UserRow, on: u.user_id == m.user_id)
    |> where([m], m.organization_id in ^ids and m.lifecycle_state == "active")
    |> group_by([m], m.organization_id)
    |> select([m], {m.organization_id, count()})
    |> Repo.all()
    |> Map.new()
  end

  def members(organization_id, limit) do
    OrganizationMembershipRow
    |> join(:inner, [m], u in UserRow, on: u.user_id == m.user_id)
    |> where([m], m.organization_id == ^organization_id and m.lifecycle_state == "active")
    |> order_by([_m, u], asc: u.display_name, asc: u.email)
    |> limit(^limit)
    |> select([m, u], %{user_id: u.user_id, name: u.display_name, email: u.email, role: m.role})
    |> Repo.all()
  end

  def pending_invitations(organization_id, limit) do
    OrganizationInvitationRow
    |> join(:left, [i], u in UserRow, on: u.user_id == i.invited_by_user_id)
    |> where([i], i.organization_id == ^organization_id and i.status == "pending")
    |> order_by([i], desc: i.inserted_at)
    |> limit(^limit)
    |> select([i, u], %{
      id: i.organization_invitation_id,
      email: i.email,
      role: i.membership_role,
      # #470: the inviter's display name only, never the email (nil without one).
      inviter: fragment("NULLIF(?, '')", u.display_name),
      invited_at: i.inserted_at,
      expires_at: i.expires_at
    })
    |> Repo.all()
  end
end
