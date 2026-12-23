# planes:home root
# Every audit source has a publisher: an integration test over Platform, Ground network and Workspace (DEC-ORCH-29).
defmodule Cadence.Integration.OrganizationAuditPublishersTest do
  @moduledoc """
  R108c: an audited write publishes `Cadence.Platform.Audited` for its organization and kind, and
  the entry shows after one build. One row per source whose records Platform (or the provider
  audit) owns, and R108d's one row per source of the other areas (their writes are in
  `OrganizationAuditAreaWrites`). The test reads the sources in `:organization_audit_sources`, so
  a new source with no row here fails it.
  `@publishers_pending` is what R108d adds: the sources whose areas publish in the next node.
  """
  use Cadence.DataCase, async: false

  alias Cadence.GroundNetwork.AuditSources.ProviderAccountEvents
  alias Cadence.GroundNetwork.ProviderAudit
  alias Cadence.GroundNetwork.ProviderAudit.Contracts.ProviderAuditEntry
  alias Cadence.Integration.OrganizationAuditAreaWrites
  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Accounts.{MembershipAdministration, OrganizationMembershipRow, UserRow}
  alias Cadence.Platform.Audited
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.ScopedSettings
  alias Cadence.Workspace.OrganizationAudit

  alias Cadence.Workspace.OrganizationAudit.{
    AccessEvents,
    AccountEvents,
    PlatformEvents,
    Refresher,
    SettingsEvents
  }

  @org "org-publishers"
  @topic {:cadence, :platform, :audited}

  @area_writes ~w(revision model commanding alarm plan policy contact data_source dashboard dashboard_config)a

  # Source module => {kind it publishes, write that makes one of its records}.
  @publishers %{
    SettingsEvents => {"config", :settings},
    AccessEvents => {"access", :access},
    AccountEvents => {"account", :account},
    PlatformEvents => {"platform", :platform},
    ProviderAccountEvents => {"provider_accounts", :provider},
    Cadence.Fleet.AuditSources.RevisionEvents => {"config", :revision},
    Cadence.Fleet.AuditSources.ModelEvents => {"config", :model},
    Cadence.Commanding.AuditSources.CommandEvents => {"commanding", :commanding},
    Cadence.Telemetry.AuditSources.AlarmEvents => {"alarms", :alarm},
    Cadence.ContactPlanning.AuditSources.PlanEvents => {"contacts", :plan},
    Cadence.ContactPlanning.AuditSources.PolicyEvents => {"contacts", :policy},
    Cadence.Contacts.AuditSources.ContactEvents => {"contacts", :contact},
    Cadence.DataConnections.AuditSources.DataSourceEvents => {"data", :data_source},
    Cadence.Workspace.OrganizationAudit.DashboardEvents => {"config", :dashboard},
    Cadence.Workspace.OrganizationAudit.DashboardConfigEvents => {"config", :dashboard_config}
  }

  defmodule Collector do
    @moduledoc false
    use GenServer

    def start_link(test_pid), do: GenServer.start_link(__MODULE__, test_pid)
    def init(test_pid), do: {:ok, test_pid}

    def handle_call({:cadence_fact, _topic, fact}, _from, test_pid) do
      send(test_pid, {:audited, fact.organization_id, fact.kind, fact.mission_id})
      {:reply, :ok, test_pid}
    end

    def handle_cast({:cadence_fact, _topic, fact}, test_pid) do
      send(test_pid, {:audited, fact.organization_id, fact.kind, fact.mission_id})
      {:noreply, test_pid}
    end
  end

  setup do
    persist_mission_scope(@org, "mission-publishers")
    person!("pub-admin", :organization_admin)
    person!("pub-member", :member)

    {:ok, collector} = start_supervised({Collector, self()})
    :ok = EventBus.subscribe(@topic, collector)
    :ok
  end

  test "every source in the audit's list has a publisher row" do
    sources = Application.fetch_env!(:cadence_workspace, :organization_audit_sources)
    known = Map.keys(@publishers)

    assert sources -- known == [], "a source with no publisher row: #{inspect(sources -- known)}"

    assert known -- sources == [],
           "a row for a source that is not listed: #{inspect(known -- sources)}"
  end

  test "every kind a source can have is a kind Audited publishes" do
    for {_source, {kind, _write}} <- @publishers, do: assert(kind in Audited.kinds())
  end

  for {source, {kind, write}} <- @publishers do
    test "#{inspect(source)}: its write publishes #{kind} and the entry shows after one build" do
      org = unquote(write) |> write() |> organization(unquote(write))
      before_count = count(org, unquote(kind))

      assert_receive {:audited, ^org, unquote(kind), _mission}, 1_000

      :ok = Refresher.refresh_now(org)
      assert count(org, unquote(kind)) > before_count
    end
  end

  # An area's write answers the `{organization, mission}` it wrote in; the Platform writes use @org.
  defp organization({org, _mission}, area) when area in @area_writes, do: org
  defp organization(_written, _platform), do: @org

  # --- writes --------------------------------------------------------------------------------

  defp write(area) when area in @area_writes,
    do: apply(OrganizationAuditAreaWrites, area, [])

  defp write(:settings) do
    section = "cadence.pass_review"
    default = %{"value" => %{}, "allow_override" => true}
    token = ScopedSettings.load(@org, nil, section, default).token
    actor = %{id: "pub-admin", name: "Pub"}

    {:ok, _revision} =
      ScopedSettings.save(@org, nil, section, default, token, %{"value" => %{"a" => 1}}, actor)
  end

  defp write(:access) do
    {:ok, _} =
      MembershipAdministration.change_role(@org, "pub-member", :organization_admin, "pub-admin")
  end

  defp write(:account),
    do: Accounts.AccountEvents.record("pub-member", "pub-member", "password_changed", %{})

  defp write(:platform) do
    :ok =
      PlatformAudit.record_event("pub-admin", "organization_created", %{
        organization_id: @org,
        target: {"organization", @org, "Publishers"}
      })
  end

  defp write(:provider) do
    {:ok, _entry} =
      ProviderAudit.append(
        ProviderAuditEntry.new(%{
          organization_id: @org,
          provider_account_id: "account-publishers",
          action: "provider_credential.rotated",
          outcome: "succeeded",
          recorded_at: DateTime.utc_now(),
          source_document: %{"kind" => "cadence"},
          actor_document: %{"kind" => "system"}
        })
      )
  end

  defp count(org, kind) do
    now = DateTime.utc_now()

    %{events: events} =
      OrganizationAudit.list(org, %{
        from: ~U[2000-01-01 00:00:00Z],
        to: DateTime.add(now, 3600),
        kinds: [kind],
        actor_id: nil,
        mission_id: nil,
        offset: 0,
        limit: 200
      })

    length(events)
  end

  defp person!(id, role) do
    Repo.insert!(
      UserRow.changeset(User.new(%{user_id: id, email: "#{id}@example.test", display_name: id}))
    )

    Repo.insert!(
      OrganizationMembershipRow.changeset(
        OrganizationMembership.new(%{user_id: id, organization_id: @org, role: role})
      )
    )
  end
end
