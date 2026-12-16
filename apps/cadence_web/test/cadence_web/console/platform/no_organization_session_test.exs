defmodule CadenceWeb.Console.Platform.NoOrganizationSessionTest do
  @moduledoc """
  The console's no-organization screen reads the session's `pending_invitations_count`.
  """
  use CadenceWeb.ConnCase, async: true
  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Accounts.OrganizationInvitationRow
  alias Cadence.Platform.Notifications
  alias Cadence.Platform.Notifications.Contracts.Notification
  alias Cadence.Platform.Repo
  alias CadenceWeb.TestFixtures

  test "a user without invitations has none counted" do
    user = TestFixtures.persist_user!()
    assert no_organization_page(TestFixtures.member_conn(user))["pending_invitations_count"] == 0
  end

  test "reading an invitation notification does not hide a pending invitation" do
    user = TestFixtures.persist_user!()
    invitation!(user)
    assert [notification] = Notifications.list_notifications(user.user_id)

    assert {:ok, _} =
             Notifications.mark_notification_read(notification.notification_id, user.user_id)

    assert no_organization_page(TestFixtures.member_conn(user))["pending_invitations_count"] == 1
  end

  test "notification badges do not substitute for usable invitations" do
    user = TestFixtures.persist_user!()
    expired = invitation!(user)
    revoked = invitation!(user)

    Repo.get!(OrganizationInvitationRow, expired.organization_invitation_id)
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(), -60))
    |> Repo.update!()

    Repo.get!(OrganizationInvitationRow, revoked.organization_invitation_id)
    |> Ecto.Changeset.change(status: "revoked")
    |> Repo.update!()

    assert {:ok, _} =
             Notifications.persist_notification(
               Notification.new(%{
                 user_id: user.user_id,
                 kind: :organization_invitation,
                 title: "Old invitation",
                 metadata: %{}
               })
             )

    assert no_organization_page(TestFixtures.member_conn(user))["pending_invitations_count"] == 0
    invitation!(user)
    invitation!(user)
    assert no_organization_page(TestFixtures.member_conn(user))["pending_invitations_count"] == 2
  end

  defp invitation!(user) do
    org = TestFixtures.persist_org!()
    admin = TestFixtures.persist_user!()

    assert {:ok, %{invitation: invitation}} =
             Accounts.establish_organization_access(user.email, org.organization_id,
               force_invitation: true,
               invited_by_user_id: admin.user_id
             )

    invitation
  end

  # What the console's no-organization screen reads.
  defp no_organization_page(conn),
    do: conn |> get("/api/v1/session") |> json_response(200) |> Map.fetch!("data")
end
