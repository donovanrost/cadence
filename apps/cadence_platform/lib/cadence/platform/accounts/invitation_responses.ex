defmodule Cadence.Platform.Accounts.InvitationResponses do
  @moduledoc """
  A signed-in user's own invitations (§11 L21): declining one by id (the pending list is
  `Cadence.Platform.PendingInvitations`). Accepting by id is `Accounts.accept_invitation_as_user/2`.
  The token path (L5, signed in or out) resolves its token to an id and calls the same functions.

  Pending uses the same predicate as `Accounts.count_pending_invitations_for_user/1`: status
  pending, not expired, the email of an active user.
  """

  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Accounts.Contracts.OrganizationInvitation
  alias Cadence.Platform.Accounts.OrganizationInvitationRow
  alias Cadence.Platform.Audited
  alias Cadence.Platform.Repo

  @doc """
  Declines a pending invitation addressed to the user. Final: the status becomes `declined`,
  recorded with who and when (`metadata.declined_by_user_id`, `declined_at`).
  """
  @spec decline_invitation_as_user(binary(), binary()) ::
          {:ok, OrganizationInvitation.t()}
          | {:error,
             :user_not_found
             | :invitation_not_found
             | :invitation_not_pending
             | :invitation_expired
             | :email_mismatch
             | term()}
  def decline_invitation_as_user(user_id, invitation_id)
      when is_binary(user_id) and is_binary(invitation_id) do
    Repo.transaction(fn ->
      with {:ok, user} <- Accounts.fetch_user(user_id),
           {:ok, row, invitation} <- Accounts.lock_pending_invitation(Repo, invitation_id),
           true <- Accounts.invitation_for_user?(user, invitation) || {:error, :email_mismatch},
           {:ok, declined} <- mark_declined(row, user.user_id) do
        declined
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> announce()
  end

  defp announce({:ok, %{organization_id: organization_id}} = result),
    do: Audited.publish_result(result, organization_id, "access")

  defp announce(result), do: result

  defp mark_declined(row, user_id) do
    metadata =
      Map.merge(row.metadata || %{}, %{
        "declined_by_user_id" => user_id,
        "declined_at" => DateTime.to_iso8601(DateTime.utc_now())
      })

    row
    |> OrganizationInvitationRow.update_changeset(%{
      status: "declined",
      membership_role: row.membership_role,
      grant_platform_admin: row.grant_platform_admin,
      expires_at: row.expires_at,
      metadata: metadata
    })
    |> Repo.update()
    |> case do
      {:ok, updated} -> {:ok, OrganizationInvitationRow.to_domain(updated)}
      {:error, changeset} -> {:error, changeset}
    end
  end
end
