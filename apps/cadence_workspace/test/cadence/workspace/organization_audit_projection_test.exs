defmodule Cadence.Workspace.OrganizationAuditProjectionTest do
  @moduledoc """
  S5b: the organization audit reads its Workspace table, not each domain's records. Over one
  seeded organization (two missions, members who join, change role and leave, settings changes
  at several times, account events, a platform event) the table's pages, filters and order are
  the ones the request-time merge gave (S5b compared the two over this organization, every filter
  and page boundary, before the merge was deleted).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.ChangeSets.Ledger
  alias Cadence.Platform.Accounts.{AccountEventRow, AccountEvents}
  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Accounts.{MembershipAdministration, OrganizationMembershipRow, UserRow}
  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.ScopedSettings.RevisionRow
  alias Cadence.Workspace.OrganizationAudit
  alias Cadence.Workspace.OrganizationAudit.Refresher

  alias Cadence.Fleet.AuditSources.RevisionEvents

  alias Cadence.Workspace.OrganizationAudit.{
    BuildRow,
    EntryRow,
    PlatformEvents,
    Projection,
    Sources
  }

  @org "org-s5b"

  setup do
    persist_mission_scope(@org, "mission-s5b-a")
    persist_mission_scope(@org, "mission-s5b-b")
    # A read no longer creates a mission's ledger (r1 baseline): these missions have one.
    for mission <- ["mission-s5b-a", "mission-s5b-b"], do: Ledger.ensure_head(@org, mission)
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
    first = listed(@org, %{offset: 0, limit: 2})
    assert first.events == Enum.take(all, 2)
    assert first.next_offset == 2

    last = listed(@org, %{offset: length(all) - 1, limit: 2})
    assert last.events == Enum.take(all, -1)
    assert last.next_offset == nil

    exact = listed(@org, %{offset: 0, limit: length(all)})
    assert exact.next_offset == nil
  end

  test "a read never builds: it says it was never built, and a build is kept for the bound" do
    assert Repo.aggregate(BuildRow, :count) == 0
    never = OrganizationAudit.list(@org, %{offset: 0, limit: 200})
    assert never.built_at == nil
    assert never.events == []
    assert Repo.aggregate(BuildRow, :count) == 0

    count = length(list(%{}))
    assert Repo.aggregate(BuildRow, :count) == 1
    assert %DateTime{} = OrganizationAudit.list(@org, %{offset: 0, limit: 200}).built_at

    AccountEvents.record("mira-s5b", "mira-s5b", "password_changed", %{})
    unbuilt = OrganizationAudit.list(@org, %{offset: 0, limit: 200}).events
    assert length(unbuilt) == count

    :ok = Projection.rebuild(@org)
    assert length(list(%{})) == count + 1
  end

  describe "the table holds every entry" do
    test "more account events than the old 500 cap: an old window gets exactly the old ones" do
      base = ~U[2026-02-01 00:00:00.000000Z]

      for n <- 0..519 do
        Repo.insert!(%AccountEventRow{
          account_event_id: "acev-s5b-#{n}",
          user_id: "mira-s5b",
          actor_id: "mira-s5b",
          action: "password_changed",
          details: %{},
          occurred_at: DateTime.add(base, n, :second)
        })
      end

      window = %{kinds: ["account"], from: base, to: DateTime.add(base, 20, :second), limit: 200}
      events = listed(@org, Map.put(window, :offset, 0)).events

      assert length(events) == 20
      assert Enum.map(events, & &1.at) |> Enum.min(DateTime) == base

      all = listed(@org, %{kinds: ["account"], offset: 0, limit: 1_000})
      assert length(all.events) == 521
      assert all.next_offset == nil
    end

    test "more settings revisions than the old ten: the oldest are there" do
      for version <- 3..14, do: settings!("cadence.pass_review", version, "kit-s5b", version)

      window = %{
        kinds: ["config"],
        from: ~U[2026-01-01 00:02:30Z],
        to: ~U[2026-01-01 00:20:00Z],
        offset: 0,
        limit: 200
      }

      events = listed(@org, window).events

      assert length(events) == 12
      assert events |> Enum.map(& &1.at) |> Enum.min(DateTime) == ~U[2026-01-01 00:03:00.000000Z]
    end
  end

  describe "refresh asks for what is new" do
    setup do
      Application.put_env(:cadence_workspace, :organization_audit_overlap_ms, 1_000)

      on_exit(fn ->
        Application.put_env(:cadence_workspace, :organization_audit_overlap_ms, 315_360_000_000)
      end)
    end

    test "a new entry arrives once; an unchanged one stays one row; an entry older than the watermark waits for a rebuild" do
      count = length(list(%{}))
      rows = Repo.aggregate(EntryRow, :count)
      assert rows == count

      AccountEvents.record("mira-s5b", "mira-s5b", "password_changed", %{})
      assert length(list(%{})) == count + 1
      assert length(list(%{})) == count + 1
      assert Repo.aggregate(EntryRow, :count) == rows + 1

      settings!("cadence.pass_review", 9, "kit-s5b", 9)
      assert length(list(%{})) == count + 1

      :ok = Projection.rebuild(@org)
      assert length(list(%{})) == count + 2
    end

    test "a refresh reads each source only for what is since the watermark" do
      _ = list(%{})
      since = DateTime.add(DateTime.utc_now(), -1, :second)

      assert [] =
               Sources.collect(
                 @org,
                 DateTime.add(since, 3_600, :second)
               )

      assert length(Sources.collect(@org, nil)) >= 8
    end
  end

  test "the registered sources implement the contract, in the merge's order" do
    modules = Sources.modules()
    assert length(modules) == 15

    for module <- modules do
      assert Cadence.Contribution.Audit.Source in (module.module_info(:attributes)
                                                   |> Keyword.get_values(:behaviour)
                                                   |> List.flatten())
    end

    assert hd(modules) == RevisionEvents
    assert List.last(modules) == PlatformEvents
  end

  defp list(filter),
    do: listed(@org, Map.merge(%{offset: 0, limit: 200}, filter)).events

  defp settings!(section, minute, actor, version \\ nil) do
    at = DateTime.add(~U[2026-01-01 00:00:00.000000Z], minute * 60, :second)

    Repo.insert!(
      RevisionRow.changeset(%{
        revision_id: "settings-s5b-#{section}-#{minute}-#{actor}",
        organization_id: @org,
        scope_key: "organization",
        section_id: section,
        version: version || minute,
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

  # The read of the projection after a build (a read never builds).
  defp listed(org, opts) do
    :ok = Refresher.refresh_now(org)
    OrganizationAudit.list(org, opts)
  end
end
