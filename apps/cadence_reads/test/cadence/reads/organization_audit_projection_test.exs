defmodule Cadence.Reads.OrganizationAuditProjectionTest do
  @moduledoc """
  S5b: the organization audit reads its Workspace table, not each domain's records. Over one
  seeded organization (two missions, members who join, change role and leave, settings changes
  at several times, account events, a platform event) the table's page equals the request-time
  merge's for every filter and every page boundary.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.Accounts.AccountEvents
  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Accounts.{MembershipAdministration, OrganizationMembershipRow, UserRow}
  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.ScopedSettings.RevisionRow
  alias Cadence.Reads.OrganizationAudit

  @org "org-s5b"

  setup do
    persist_mission_scope(@org, "mission-s5b-a")
    persist_mission_scope(@org, "mission-s5b-b")
    person!("mira-s5b", "Mira K.", :organization_admin)
    person!("rae-s5b", "Rae Removed", :member)
    person!("kit-s5b", "Kit", :member)

    {:ok, _} = MembershipAdministration.remove_member(@org, "rae-s5b", "mira-s5b")

    {:ok, _} =
      MembershipAdministration.change_role(@org, "kit-s5b", :organization_admin, "mira-s5b")

    for {section, minute, actor} <- [
          {"cadence.pass_review", 1, "mira-s5b"},
          {"cadence.pass_review", 2, "rae-s5b"},
          {"cadence.governance", 2, "kit-s5b"}
        ] do
      settings!(section, minute, actor)
    end

    AccountEvents.record("mira-s5b", "mira-s5b", "password_changed", %{})

    :ok =
      PlatformAudit.record_event("pat-s5b", "organization_created", %{
        organization_id: @org,
        target: {"organization", @org, "Org s5b"}
      })

    :ok
  end

  @filters [
    %{},
    %{mission_id: "mission-s5b-a"},
    %{mission_id: "mission-s5b-b", kinds: ["config"]},
    %{kinds: ["access", "account"]},
    %{actor_id: "mira-s5b"},
    %{actor_id: "nobody"},
    %{from: ~U[2026-01-01 00:01:30Z]},
    %{to: ~U[2026-01-01 00:02:00Z]},
    %{from: ~U[2026-01-01 00:01:00Z], to: ~U[2026-01-01 00:02:01Z]}
  ]

  test "every filter returns the merge's page" do
    for filter <- @filters, offset <- [0, 1, 3], limit <- [2, 5, 200] do
      opts = Map.merge(%{offset: offset, limit: limit}, filter)

      assert OrganizationAudit.list(@org, opts) == OrganizationAudit.list_by_merge(@org, opts),
             inspect(opts)
    end
  end

  test "the seeded organization has entries to compare" do
    events = OrganizationAudit.list(@org, %{offset: 0, limit: 200}).events
    assert length(events) >= 8

    assert Enum.map(events, & &1.kind) |> Enum.uniq() |> Enum.sort() ==
             ~w(access account config platform)
  end

  defp settings!(section, minute, actor) do
    at = DateTime.add(~U[2026-01-01 00:00:00.000000Z], minute * 60, :second)

    Repo.insert!(
      RevisionRow.changeset(%{
        revision_id: "settings-s5b-#{section}-#{minute}-#{actor}",
        organization_id: @org,
        scope_key: "organization",
        section_id: section,
        version: minute,
        document: %{"value" => %{}, "allow_override" => true},
        actor_id: actor,
        actor_name: "x"
      })
    )
    |> Ecto.Changeset.change(inserted_at: at)
    |> Repo.update!()
  end

  defp person!(id, name, role) do
    Repo.insert!(
      UserRow.changeset(User.new(%{user_id: id, email: "#{id}@example.test", display_name: name}))
    )

    Repo.insert!(
      OrganizationMembershipRow.changeset(
        OrganizationMembership.new(%{user_id: id, organization_id: @org, role: role})
      )
    )
  end
end
