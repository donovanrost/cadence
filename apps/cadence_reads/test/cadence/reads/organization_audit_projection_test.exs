defmodule Cadence.Reads.OrganizationAuditProjectionTest do
  @moduledoc """
  S5b: the organization audit reads its Workspace table, not each domain's records. Over one
  seeded organization (two missions, members who join, change role and leave, settings changes
  at several times, account events, a platform event) the table's pages, filters and order are
  the ones the request-time merge gave (S5b compared the two over this organization, every filter
  and page boundary, before the merge was deleted).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.Accounts.AccountEvents
  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Accounts.{MembershipAdministration, OrganizationMembershipRow, UserRow}
  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.ScopedSettings.RevisionRow
  alias Cadence.Reads.OrganizationAudit
  alias Cadence.Reads.OrganizationAudit.Projection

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

  test "newest first; the settings changes made at one instant keep the order the sources give" do
    events = list(%{})
    assert Enum.map(events, & &1.at) == Enum.sort(Enum.map(events, & &1.at), {:desc, DateTime})

    assert [
             {~U[2026-01-01 00:02:00.000000Z],
              "Changed Governance settings (organization default)"},
             {~U[2026-01-01 00:02:00.000000Z],
              "Changed Pass review settings (organization default)"},
             {~U[2026-01-01 00:01:00.000000Z],
              "Changed Pass review settings (organization default)"}
           ] ==
             events
             |> Enum.filter(&(&1.at.year == 2026 and &1.at.month == 1))
             |> Enum.map(&{&1.at, &1.action})
  end

  test "kinds, actor and window narrow the page in SQL" do
    assert list(%{kinds: ["account"]}) |> Enum.map(& &1.action) == ["Changed their password"]
    assert list(%{kinds: ["access", "account"]}) |> Enum.all?(&(&1.kind in ["access", "account"]))

    assert [%{actor: %{id: "kit-s5b", name: "Kit"}}] =
             list(%{actor_id: "kit-s5b", kinds: ["config"]})

    assert list(%{actor_id: "nobody"}) == []

    assert list(%{from: ~U[2026-01-01 00:01:30Z], to: ~U[2026-01-01 00:02:30Z]}) |> length() == 2
    assert list(%{to: ~U[2026-01-01 00:02:00Z]}) |> length() == 1
  end

  test "a mission filter keeps the organization's own sources and one mission's" do
    all = list(%{})
    only_a = list(%{mission_id: "mission-s5b-a"})

    assert Enum.reject(all, &(&1.mission && &1.mission.id == "mission-s5b-b")) == only_a
    assert Enum.any?(all, &(&1.mission && &1.mission.id == "mission-s5b-b"))
    assert Enum.filter(only_a, &is_nil(&1.mission)) == Enum.filter(all, &is_nil(&1.mission))
    assert list(%{mission_id: "no-such-mission"}) == Enum.filter(all, &is_nil(&1.mission))
  end

  test "pages end where the log ends" do
    all = list(%{})
    first = OrganizationAudit.list(@org, %{offset: 0, limit: 2})
    assert first.events == Enum.take(all, 2)
    assert first.next_offset == 2

    last = OrganizationAudit.list(@org, %{offset: length(all) - 1, limit: 2})
    assert last.events == Enum.take(all, -1)
    assert last.next_offset == nil

    exact = OrganizationAudit.list(@org, %{offset: 0, limit: length(all)})
    assert exact.next_offset == nil
  end

  test "an organization with no entries is built by its first read, then kept for the bound" do
    assert Repo.aggregate(Cadence.Reads.OrganizationAudit.BuildRow, :count) == 0
    count = length(list(%{}))
    assert Repo.aggregate(Cadence.Reads.OrganizationAudit.BuildRow, :count) == 1

    Application.put_env(:cadence_reads, :organization_audit_ttl_ms, 60_000)
    on_exit(fn -> Application.put_env(:cadence_reads, :organization_audit_ttl_ms, 0) end)

    AccountEvents.record("mira-s5b", "mira-s5b", "password_changed", %{})
    assert length(list(%{})) == count

    :ok = Projection.rebuild(@org)
    assert length(list(%{})) == count + 1
  end

  defp list(filter),
    do: OrganizationAudit.list(@org, Map.merge(%{offset: 0, limit: 200}, filter)).events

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
