defmodule Cadence.Workspace.AdministrationTest do
  @moduledoc """
  #470: the platform admin area (Admin › Organizations, Service identities, Audit) may name
  anyone across organizations, because its readers are platform administrators in admin mode.
  That is enforced at the read, not only at the controller (api-ops): each read, and
  `Administration.platform_display_names/2` itself, refuses any other scope. People are named by display name only, never
  by email. Only `Cadence.Workspace.Administration.*` may call `platform_display_names` (the guard below).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.Contracts.User
  alias Cadence.Platform.Accounts.{OrganizationMembershipRow, UserRow}

  alias Cadence.Platform.PlatformAudit, as: AuditEvents

  alias Cadence.Platform.PlatformDirectory
  alias Cadence.Workspace.Administration

  alias Cadence.Workspace.Administration.{
    ConsoleOrganizations,
    ConsoleServiceIdentities,
    PlatformAudit
  }

  alias Cadence.Platform.Auth.Contracts.Scope

  @org "org-470-platform"

  setup do
    persist_mission_scope(@org, "mission-470-platform")
    admin = person!("admin-470", "Ada Admin", [:platform_admin])
    member = person!("member-470", "Mira K.", [])
    nameless = person!("nameless-470p", "Placeholder", [])
    {1, _} = Repo.update_all(where(UserRow, user_id: "nameless-470p"), set: [display_name: ""])

    Repo.insert!(
      OrganizationMembershipRow.changeset(
        OrganizationMembership.new(%{
          user_id: member.user_id,
          organization_id: @org,
          role: :member
        })
      )
    )

    %{
      admin: Scope.new(%{user: admin, admin_mode?: true}),
      not_in_admin_mode: Scope.new(%{user: admin, admin_mode?: false}),
      member: Scope.new(%{user: member, organization_id: @org})
    }
  end

  describe "refused at the read for anyone but a platform admin in admin mode" do
    test "platform_display_names", c do
      for scope <- [c.member, c.not_in_admin_mode, nil] do
        assert {:error, :unavailable} =
                 Administration.platform_display_names(scope, ["member-470"])
      end
    end

    test "the platform audit, organizations and service identities", c do
      for scope <- [c.member, c.not_in_admin_mode] do
        assert {:error, :unavailable} = PlatformAudit.list(scope, %{})
        assert {:error, :unavailable} = ConsoleOrganizations.list(scope, %{})
        assert {:error, :unavailable} = ConsoleServiceIdentities.list(scope, %{})
        assert {:error, :unavailable} = ConsoleServiceIdentities.row(scope, @org, "any")
      end
    end
  end

  describe "names by display name only, never the email" do
    test "platform_display_names: anyone, in any organization; nil without a display name", c do
      assert {:ok, names} =
               Administration.platform_display_names(c.admin, [
                 "admin-470",
                 "member-470",
                 "nameless-470p"
               ])

      assert names == %{
               "admin-470" => "Ada Admin",
               "member-470" => "Mira K.",
               "nameless-470p" => nil
             }
    end

    test "Admin › Audit names the platform admin who acted, never by email", c do
      :ok =
        AuditEvents.record_event("nameless-470p", "organization_created", %{
          organization_id: @org,
          target: {"organization", @org, "Org"}
        })

      :ok =
        AuditEvents.record_event("admin-470", "organization_created", %{
          organization_id: @org,
          target: {"organization", @org, "Org"}
        })

      assert {:ok, %{events: events}} = PlatformAudit.list(c.admin, %{})
      names = Map.new(events, &{&1.actor.id, &1.actor.name})
      assert names["admin-470"] == "Ada Admin"
      assert names["nameless-470p"] == nil
      refute Jason.encode!(events) =~ "@example.test"
    end

    test "a pending invitation's inviter is a display name, never the email" do
      Repo.insert!(%Cadence.Platform.Accounts.OrganizationInvitationRow{
        organization_invitation_id: "inv-470",
        organization_id: @org,
        email: "invitee@elsewhere.test",
        membership_role: "member",
        status: "pending",
        invited_by_user_id: "nameless-470p",
        token_digest: "digest-470",
        token_hint: "470",
        display_name: "Invitee",
        expires_at: DateTime.add(DateTime.utc_now(), 3600)
      })

      assert [%{inviter: nil}] = PlatformDirectory.pending_invitations(@org, 10)
    end
  end

  test "only the administration modules (Platform and Workspace) call platform_display_names" do
    # The Platform layer is its own app: scan its lib too.
    libs = [
      Path.expand("../../../lib", __DIR__),
      Path.expand("../../../../cadence_platform/lib", __DIR__)
    ]

    callers =
      for lib <- libs,
          file <- Path.wildcard(Path.join(lib, "**/*.ex")),
          File.read!(file) =~ ~r/platform_display_names/,
          do: Path.relative_to(file, lib)

    assert callers != []

    for file <- callers do
      assert String.starts_with?(file, [
               "cadence/workspace/administration.ex",
               "cadence/workspace/administration/"
             ]),
             "#{file} names people for platform admins only; customer reads use Accounts.ActorRef"
    end
  end

  defp person!(id, name, capabilities) do
    user =
      User.new(%{
        user_id: id,
        email: "#{id}@example.test",
        display_name: name,
        capabilities: capabilities
      })

    Repo.insert!(UserRow.changeset(user))
    user
  end
end
