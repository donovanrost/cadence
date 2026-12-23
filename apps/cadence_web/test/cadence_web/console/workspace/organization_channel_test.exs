defmodule CadenceWeb.Console.Workspace.OrganizationChannelTest do
  @moduledoc """
  R108c: `organization:<id>` tells an open audit screen that a build of the log ended.
  """
  use CadenceWeb.ConnCase, async: true

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3]
  require Phoenix.ChannelTest

  alias Cadence.Platform.ScopedReadUpdates
  alias CadenceWeb.Console.Workspace.OrganizationChannel
  alias CadenceWeb.ConsoleSocket
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    admin = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(admin, org, role: :organization_admin)
    member = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(member, org)

    %{
      org: org,
      admin_token: TestFixtures.member_session_token!(admin),
      member_token: TestFixtures.member_session_token!(member)
    }
  end

  defp connected(token) do
    {:ok, socket} =
      Phoenix.ChannelTest.connect(ConsoleSocket, %{},
        connect_info: %{session: %{"user_session_token" => token}}
      )

    socket
  end

  test "an organization admin joins and gets the audit resource", c do
    assert {:ok, reply, _socket} =
             subscribe_and_join(
               connected(c.admin_token),
               "organization:" <> c.org.organization_id,
               %{}
             )

    assert reply.resources == OrganizationChannel.resources()
    assert "audit" in reply.resources
  end

  test "a member who is not an admin is refused, as is another organization", c do
    assert {:error, %{reason: "organization_not_found"}} =
             subscribe_and_join(
               connected(c.member_token),
               "organization:" <> c.org.organization_id,
               %{}
             )

    other = TestFixtures.persist_org!()

    assert {:error, %{reason: "organization_not_found"}} =
             subscribe_and_join(
               connected(c.admin_token),
               "organization:" <> other.organization_id,
               %{}
             )
  end

  test "a finished audit build pushes one invalidate for audit, and only for its organization",
       c do
    {:ok, _reply, _socket} =
      subscribe_and_join(connected(c.admin_token), "organization:" <> c.org.organization_id, %{})

    other = TestFixtures.persist_org!()
    :ok = ScopedReadUpdates.publish(:audit_built, other.organization_id, nil)
    refute_push("invalidate", _payload, 100)

    :ok = ScopedReadUpdates.publish(:audit_built, c.org.organization_id, nil)
    assert_push("invalidate", %{resources: ["audit"], scopes: %{}}, 1_000)
  end
end
