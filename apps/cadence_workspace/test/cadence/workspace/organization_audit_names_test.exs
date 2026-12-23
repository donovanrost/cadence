defmodule Cadence.Workspace.OrganizationAuditNamesTest do
  @moduledoc """
  #470 (#462, #146 rule C1 and its exception for the organization's own Audit; OK'd by
  ca-security, ux and lead). One test per ca-security condition:

  1. Only the organization's own Audit names former members; every other read keeps C1.
  2. Only people with a membership row in that organization, in any state. A platform admin, or
     anyone never a member, is `{user, nil, nil}`.
  3. Display name only, never the email; without one, "a member".
  4. The exception is recorded in setup.md's C1.
  5. An erased person reads unnamed (when offboarding can erase, #220).

  Plus the P1: a platform admin's act in a customer's Audit carries neither their id, nor their
  name, nor their email.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.Accounts.Contracts.User

  alias Cadence.Platform.Accounts.Contracts.OrganizationMembership
  alias Cadence.Platform.Accounts.{MembershipAdministration, OrganizationMembershipRow, UserRow}

  alias Cadence.Platform.Accounts

  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.ScopedSettings.RevisionRow
  alias Cadence.Workspace.OrganizationAudit

  @org "org-470"
  @other "org-470-other"

  setup do
    persist_mission_scope(@org, "mission-470")
    persist_mission_scope(@other, "mission-470-other")

    person!("mira-470", "Mira K.", @org, :organization_admin)
    person!("rae-470", "Rae Removed", @org, :member)
    person!("nameless-470", "Placeholder", @org, :member)
    {1, _} = Repo.update_all(where(UserRow, user_id: "nameless-470"), set: [display_name: ""])
    person!("elsewhere-470", "Ezra Elsewhere", @other, :member)
    person!("pat-470", "Pat Platform", @other, :member, [:platform_admin])

    # Mira removes Rae, who is then a former member; the nameless member's role changes.
    {:ok, _} = MembershipAdministration.remove_member(@org, "rae-470", "mira-470")

    {:ok, _} =
      MembershipAdministration.change_role(@org, "nameless-470", :organization_admin, "mira-470")

    :ok
  end

  describe "condition 1: only the organization's own Audit names former members" do
    test "the Audit names the removed member by display name" do
      assert "Removed Rae Removed from the organization" in actions(audit())
    end

    test "every other read keeps C1: the former member is unnamed and has no id" do
      assert Accounts.resolve_actor(@org, "rae-470") == %{kind: "user", id: nil, name: nil}
    end

    test "only Workspace.OrganizationAudit calls Accounts.ever_member_names/2" do
      callers =
        for file <- Path.wildcard(Path.join(lib(), "**/*.ex")),
            File.read!(file) =~ "ever_member_names(",
            not String.ends_with?(file, "platform/accounts.ex"),
            do: Path.relative_to(file, lib())

      assert callers == [
               "cadence/workspace/organization_audit.ex",
               "cadence/workspace/organization_audit/access_events.ex"
             ]
    end
  end

  describe "condition 2: only people with a membership row in this organization" do
    test "a former member's own past acts keep their name, without their id" do
      record_settings!("rae-470")
      assert settings_actor(audit()) == %{kind: "user", id: nil, name: "Rae Removed"}
      refute Jason.encode!(audit()) =~ "rae-470"
    end

    test "a current member keeps their id" do
      record_settings!("mira-470")
      assert settings_actor(audit()) == %{kind: "user", id: "mira-470", name: "Mira K."}
    end

    test "a platform admin from elsewhere, or anyone never a member, is {user, nil, nil}" do
      record_settings!("elsewhere-470")
      assert settings_actor(audit()) == %{kind: "user", id: nil, name: nil}
    end
  end

  describe "condition 3: display name only, never the email" do
    test "a member without a display name reads 'a member', and no email appears anywhere" do
      events = audit()
      assert Enum.any?(actions(events), &(&1 =~ "Changed a member's role"))
      body = Jason.encode!(events)
      refute body =~ "@example.test"
    end
  end

  describe "condition 4: the exception is recorded where the rule lives" do
    test "setup.md's C1 records it with ca-security's conditions and the OK" do
      c1 = File.read!(Path.join(root(), "docs/apogee/api/setup.md"))
      assert c1 =~ "#470"
      assert c1 =~ "own Audit"
    end
  end

  describe "condition 5: an erased person reads unnamed" do
    test "once the user row is gone, their past act is {user, nil, nil}" do
      record_settings!("mira-470")
      Repo.delete_all(where(UserRow, user_id: "mira-470"))
      assert settings_actor(audit()) == %{kind: "user", id: nil, name: nil}
    end
  end

  describe "the P1: a platform admin's act in the customer's own Audit" do
    test "carries neither their id, nor their name, nor their email" do
      :ok =
        PlatformAudit.record_event("pat-470", "organization_created", %{
          organization_id: @org,
          target: {"organization", @org, "Org 470"}
        })

      events = audit()
      assert %{actor: actor} = Enum.find(events, &(&1.kind == "platform"))
      assert actor == %{kind: "user", id: nil, name: nil}

      body = Jason.encode!(events)
      refute body =~ "pat-470"
      refute body =~ "Pat Platform"
      refute body =~ "pat-470@example.test"
    end
  end

  test "an actor with a stored name but no id is unnamed; Cadence's own keeps its name" do
    events =
      OrganizationAudit.named(
        [
          %{actor: %{kind: "user", id: nil, name: "stored@example.test"}},
          %{actor: %{kind: "service", id: nil, name: "Stored service"}},
          %{actor: %{kind: "system", id: "cadence:seed", name: "Cadence"}},
          %{actor: nil}
        ],
        @org
      )

    assert Enum.map(events, & &1.actor) == [
             %{kind: "user", id: nil, name: nil},
             %{kind: "service", id: nil, name: nil},
             %{kind: "system", id: "cadence:seed", name: "Cadence"},
             nil
           ]
  end

  describe "a former member's event key (api-ops, ca-security)" do
    test "two former members whose memberships began together get distinct keys, no user id" do
      at = ~U[2026-11-20 01:00:00.000000Z]
      for id <- ["twin-a-470", "twin-b-470"], do: person!(id, "Twin #{id}", @org, :member)

      {2, _} =
        Repo.update_all(
          where(OrganizationMembershipRow, [m], m.user_id in ["twin-a-470", "twin-b-470"]),
          set: [inserted_at: at]
        )

      for id <- ["twin-a-470", "twin-b-470"],
          do: {:ok, _} = MembershipAdministration.remove_member(@org, id, "mira-470")

      removals =
        Enum.filter(audit(), &(&1.action =~ ~r/^Removed Twin twin-[ab]-470/))

      joins = Enum.filter(audit(), &(&1.action == "Joined as member" and &1.at == at))

      assert length(removals) == 2 and length(joins) == 2
      ids = Enum.map(removals ++ joins, & &1.id)
      assert length(Enum.uniq(ids)) == 4

      keys = joins |> Enum.map(&(&1.id |> String.split(":") |> Enum.at(2))) |> Enum.sort()

      # Built from the organization and the membership row's own id, never the user id, so an id
      # held elsewhere can't be matched to it.
      membership_keys =
        for id <- ["twin-a-470", "twin-b-470"] do
          row = Repo.get_by!(OrganizationMembershipRow, organization_id: @org, user_id: id)
          key("audit-member:#{@org}:#{row.organization_membership_id}")
        end

      assert keys == Enum.sort(membership_keys)

      refute Enum.any?(
               keys,
               &(&1 in [key("audit-member:twin-a-470"), key("audit-member:twin-b-470")])
             )

      for event_id <- ids, do: refute(event_id =~ "twin-")
    end
  end

  describe "role words (ca-ux)" do
    test "the console's 'org admin'" do
      assert "Changed a member's role from member to org admin" in actions(audit())
    end

    test "a role it doesn't know drops its words, never the raw value" do
      row = Repo.get_by!(OrganizationMembershipRow, organization_id: @org, user_id: "mira-470")
      metadata = JsonDocument.unwrap_value(row.metadata) || %{}

      future = %{
        "action" => "role_changed",
        "from" => "org_admin_v2",
        "to" => "member",
        "by" => "mira-470",
        "at" => "2026-11-20T02:00:00.000000Z"
      }

      audit = List.wrap(metadata["audit"]) ++ [future]

      {1, _} =
        Repo.update_all(
          where(OrganizationMembershipRow,
            organization_membership_id: ^row.organization_membership_id
          ),
          set: [
            metadata: JsonDocument.wrap_value(Map.put(metadata, "audit", audit))
          ]
        )

      actions = actions(audit())
      assert "Changed Mira K.'s role" in actions
      refute Enum.any?(actions, &(&1 =~ "org_admin_v2"))
    end
  end

  defp key(text),
    do: :crypto.hash(:sha256, text) |> Base.url_encode64(padding: false) |> binary_part(0, 16)

  defp audit do
    :ok = OrganizationAudit.Refresher.refresh_now(@org)
    OrganizationAudit.list(@org, %{offset: 0, limit: 200}).events
  end

  defp actions(events), do: Enum.map(events, & &1.action)

  defp settings_actor(events) do
    %{actor: actor} = Enum.find(events, &(&1.target && &1.target.kind == "settings"))
    actor
  end

  defp record_settings!(actor_id) do
    Repo.insert!(
      RevisionRow.changeset(%{
        revision_id: "settings-470-#{actor_id}",
        organization_id: @org,
        scope_key: "organization",
        section_id: "cadence.pass_review",
        version: 1,
        document: %{"value" => %{}, "allow_override" => true},
        actor_id: actor_id,
        actor_name: "stored-#{actor_id}@example.test"
      })
    )
  end

  defp person!(id, name, organization_id, role, capabilities \\ []) do
    Repo.insert!(
      UserRow.changeset(
        User.new(%{
          user_id: id,
          email: "#{id}@example.test",
          display_name: name,
          capabilities: capabilities
        })
      )
    )

    Repo.insert!(
      OrganizationMembershipRow.changeset(
        OrganizationMembership.new(%{user_id: id, organization_id: organization_id, role: role})
      )
    )
  end

  defp lib, do: Path.expand("../../../lib", __DIR__)
  defp root, do: Path.expand("../../../../..", __DIR__)
end
