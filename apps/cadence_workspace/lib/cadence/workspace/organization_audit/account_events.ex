defmodule Cadence.Workspace.OrganizationAudit.AccountEvents do
  @moduledoc """
  Members' changes to their own sign-in for the organization audit (`kind: "account"`):
  password changed, a session signed out, every other session signed out. From
  `Accounts.AccountEvents`, for the organization's current and former members (a person in
  two organizations shows in both). The actor is the member; there is no target. No secrets:
  the action says only what changed.
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Platform.Accounts

  @all 2_000_000_000

  @impl true
  def entries_since(organization_id, :organization, since), do: list(organization_id, since)
  def entries_since(_organization_id, {:missions, _mission_ids}, _since), do: []

  defp list(organization_id, since) do
    organization_id
    |> Accounts.ever_member_ids()
    |> Accounts.list_account_events(@all, since)
    |> Enum.map(&event/1)
  end

  defp event(entry) do
    %{
      id: "account:#{entry.id}",
      at: entry.at,
      actor: %{kind: "user", id: entry.actor_id, name: nil},
      kind: "account",
      action: action(entry.action, entry.details),
      target: nil,
      mission: nil,
      reason: nil
    }
  end

  defp action("password_changed", %{"other_sessions_signed_out" => n}) when n > 0,
    do: "Changed their password and signed out #{sessions(n)}"

  defp action("password_changed", _details), do: "Changed their password"

  defp action("session_signed_out", %{"current" => true}),
    do: "Signed out of the session they were using"

  defp action("session_signed_out", _details), do: "Signed out one of their other sessions"

  defp action("other_sessions_signed_out", %{"count" => n}),
    do: "Signed out #{sessions(n)}"

  defp action(other, _details), do: other

  defp sessions(1), do: "1 other session"
  defp sessions(n), do: "#{n} other sessions"
end
