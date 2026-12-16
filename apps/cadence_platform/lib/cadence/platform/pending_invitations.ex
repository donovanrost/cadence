defmodule Cadence.Platform.PendingInvitations do
  @moduledoc """
  A signed-in user's pending organization invitations: unexpired, addressed to the email of the
  active user, oldest first. One statement joins the organization and the inviter. Declining one
  is `Cadence.Platform.Accounts.InvitationResponses`.
  """

  import Ecto.Query

  alias Cadence.Platform.Accounts.{OrganizationInvitationRow, UserRow}
  alias Cadence.Platform.Organizations.OrganizationRow
  alias Cadence.Platform.Repo

  @type pending :: %{
          organization_invitation_id: binary(),
          organization: %{id: binary(), slug: binary(), name: binary()},
          membership_role: binary(),
          invited_by: %{name: binary() | nil} | nil,
          invited_at: DateTime.t(),
          expires_at: DateTime.t()
        }

  @doc "Pending, unexpired invitations for the user's current email, oldest first."
  @spec for_user(binary()) :: [pending()]
  def for_user(user_id) when is_binary(user_id) do
    now = DateTime.utc_now()

    OrganizationInvitationRow
    |> join(:inner, [i], u in UserRow, on: u.email == i.email)
    |> join(:inner, [i], o in OrganizationRow, on: o.organization_id == i.organization_id)
    |> join(:left, [i], inviter in UserRow, on: inviter.user_id == i.invited_by_user_id)
    |> where(
      [i, u],
      u.user_id == ^user_id and u.lifecycle_state == "active" and i.status == "pending" and
        i.expires_at > ^now
    )
    |> order_by([i], asc: i.inserted_at, asc: i.organization_invitation_id)
    |> select([i, _u, o, inviter], %{
      organization_invitation_id: i.organization_invitation_id,
      organization: %{id: o.organization_id, slug: o.slug, name: o.display_name},
      membership_role: i.membership_role,
      inviter_id: inviter.user_id,
      inviter_name: coalesce(inviter.display_name, inviter.email),
      invited_at: i.inserted_at,
      expires_at: i.expires_at
    })
    |> Repo.all()
    |> Enum.map(fn row ->
      row
      |> Map.put(:invited_by, row.inviter_id && %{name: row.inviter_name})
      |> Map.drop([:inviter_id, :inviter_name])
      |> Map.update!(:invited_at, &to_utc/1)
    end)
  end

  defp to_utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
  defp to_utc(at), do: at
end
