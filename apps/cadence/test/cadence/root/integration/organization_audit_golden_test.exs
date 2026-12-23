# planes:home root
# Builds the organization audit over Fleet, Platform and Workspace records together: an integration test (DEC-ORCH-29).
defmodule Cadence.Integration.OrganizationAuditGoldenTest do
  @moduledoc """
  R108a: what `OrganizationAudit.Sources.collect/2` returns (every entry's key, mission position,
  source position, sequence and event, in the order returned) over a three-mission organization
  does not change when the sources are read for all missions at once instead of once per mission.

  The dump in `test/fixtures/organization_audit_golden.exs` was taken on the code that read every
  source once per mission (before R108a). Times and generated ids the seeds cannot fix (the
  baseline revision, the members' joins, dashboard ids) are normalized: a time is its rank among the
  dump's times, a generated id its order of appearance. Run with `UPDATE_GOLDEN=1` to rewrite it
  (only when the entries are meant to change).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.ChangeSets.Ledger
  alias Cadence.Integration.OrganizationAuditGoldenSeeds
  alias Cadence.Models.MissionModels.RevisionRow, as: ModelRevisionRow
  alias Cadence.Platform.Accounts.AccountEvents
  alias Cadence.Platform.Accounts.Contracts.{OrganizationMembership, User}
  alias Cadence.Platform.Accounts.{MembershipAdministration, OrganizationMembershipRow, UserRow}
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.ScopedSettings.RevisionRow, as: SettingsRow
  alias Cadence.Workspace.DashboardDefinitions.Contracts.Document
  alias Cadence.Workspace.DashboardDefinitions.Documents
  alias Cadence.Workspace.OrganizationAudit.Sources

  @org "org-gold"
  @missions [
    {"mission-gold-a", "Alpha"},
    {"mission-gold-b", "Bravo"},
    {"mission-gold-c", "Charlie"}
  ]
  @base ~U[2026-01-01 00:00:00.000000Z]
  @golden Path.expand("../../../fixtures/organization_audit_golden.exs", __DIR__)
  @actor %{"kind" => "user", "id" => "gold-mira", "name" => "stored"}

  setup do
    for {id, name} <- @missions, do: persist_mission_scope(@org, id, mission_name: name)
    seed()
    :ok
  end

  test "the entries are the ones the per-mission reads gave" do
    dump = normalize(Sources.collect(@org, nil))
    assert length(dump) > 25

    if System.get_env("UPDATE_GOLDEN") == "1" do
      File.write!(
        @golden,
        inspect(dump, limit: :infinity, pretty: true, printable_limit: :infinity) <> "\n"
      )
    end

    {golden, _binding} = Code.eval_file(@golden)
    assert dump == golden
  end

  describe "every source" do
    test "answers all the missions as it answers each one alone" do
      ids = Enum.map(@missions, &elem(&1, 0))

      for source <- Sources.modules() do
        all = source.entries_since(@org, {:missions, ids}, nil)
        assert Enum.all?(all, &(&1.mission_id in ids)), inspect(source)

        for id <- ids do
          alone = source.entries_since(@org, {:missions, [id]}, nil)
          assert Enum.filter(all, &(&1.mission_id == id)) == alone, "#{inspect(source)} #{id}"
        end
      end
    end

    test "returns at least the entries at or after since, whatever it reads from SQL" do
      ids = Enum.map(@missions, &elem(&1, 0))
      since = at(25)
      recent = fn events -> Enum.filter(events, &(DateTime.compare(&1.at, since) != :lt)) end

      for source <- Sources.modules(), scope <- [{:missions, ids}, :organization] do
        assert recent.(source.entries_since(@org, scope, since)) ==
                 recent.(source.entries_since(@org, scope, nil)),
               "#{inspect(source)} #{inspect(scope)}"
      end

      assert Enum.any?(Sources.collect(@org, since))
      assert length(Sources.collect(@org, since)) < length(Sources.collect(@org, nil))
    end
  end

  # --- seeds ---------------------------------------------------------------------------------

  defp seed do
    person!("gold-mira", "Mira K.", :organization_admin)
    person!("gold-rae", "Rae Removed", :member)
    person!("gold-kit", "Kit", :member)
    {:ok, _} = MembershipAdministration.remove_member(@org, "gold-rae", "gold-mira")

    {:ok, _} =
      MembershipAdministration.change_role(@org, "gold-kit", :organization_admin, "gold-mira")

    AccountEvents.record("gold-mira", "gold-mira", "password_changed", %{})

    :ok =
      PlatformAudit.record_event("gold-pat", "organization_created", %{
        organization_id: @org,
        target: {"organization", @org, "Org gold"}
      })

    revisions()
    models()
    settings()
    dashboards()
    OrganizationAuditGoldenSeeds.seed(@org)
  end

  defp revisions do
    for {{mission, _name}, applied} <- Enum.zip(@missions, [2, 1, 0]) do
      # The baseline (r1) is made now; its time is normalized.
      Ledger.ensure_head(@org, mission)

      for n <- 1..applied//1, do: apply_revision!(mission, n)
    end
  end

  defp apply_revision!(mission, n) do
    {:ok, _} =
      Repo.transaction(fn ->
        head = Ledger.lock_head(@org, mission)

        attrs = %{
          kind: if(n == 2, do: "rollback", else: "change_set"),
          rolls_back_to: if(n == 2, do: 1),
          applied_by: @actor,
          submitted_by: @actor,
          applied_at: at(10 * n),
          reason: "reason #{n}",
          summary: "summary #{n}"
        }

        entries =
          for i <- 1..n,
              do: %{
                kind: "spacecraft_profile",
                entity_id: "e#{i}",
                op: :create,
                previous: nil,
                proposed: %{"n" => i}
              }

        {:ok, revision} = Ledger.record(head, attrs, entries)
        revision
      end)
  end

  defp models do
    model!("mission-gold-a", "model-gold-1", "approved", at(20), %{
      "kind" => "user",
      "id" => "gold-mira",
      "display_name" => "Mira K.",
      "replay" => "passed"
    })

    model!("mission-gold-a", "model-gold-2", "rejected", at(30), %{
      "kind" => "user",
      "id" => "gold-kit",
      "display_name" => "Kit",
      "reason" => "wrong limits"
    })

    model!("mission-gold-b", "model-gold-3", "approved", at(25), %{
      "kind" => "user",
      "id" => "gold-mira",
      "display_name" => "Mira K.",
      "retroactive" => true
    })

    # A fixture approval (no person) is not an audit line.
    model!("mission-gold-b", "model-gold-4", "approved", at(26), %{
      "kind" => "system",
      "id" => "fixture"
    })
  end

  defp model!(mission, id, status, at, by) do
    Repo.insert!(%ModelRevisionRow{
      revision_id: id,
      organization_id: @org,
      mission_id: mission,
      status: status,
      compiler_version: "1",
      content_sha256: "sha-#{id}",
      declaration_count: 0,
      diagnostic_count: 0,
      revision_document: JsonDocument.wrap_value(%{}),
      approved_by: if(status == "approved", do: JsonDocument.wrap_value(by)),
      approved_at: if(status == "approved", do: at),
      rejected_by: if(status == "rejected", do: JsonDocument.wrap_value(by)),
      rejected_at: if(status == "rejected", do: at)
    })
  end

  defp settings do
    governance = "cadence.governance"

    org_audit = %{
      "scope" => "organization",
      "before" => %{"value" => %{"approval_requirement" => "direct"}, "allow_override" => true},
      "after" => %{
        "value" => %{"approval_requirement" => "independent"},
        "allow_override" => true
      },
      "missions" => [
        %{"mission_id" => "mission-gold-a", "before" => "direct", "after" => "independent"},
        %{"mission_id" => "mission-gold-b", "before" => "direct", "after" => "independent"}
      ]
    }

    mission_audit = %{
      "scope" => "mission",
      "before" => %{"effective" => %{"approval_requirement" => "direct"}, "override" => nil},
      "after" => %{
        "effective" => %{"approval_requirement" => "independent"},
        "override" => %{"approval_requirement" => "independent"}
      }
    }

    setting!(nil, "cadence.pass_review", 1, 1, %{})
    setting!(nil, governance, 1, 2, %{})
    setting!(nil, governance, 2, 3, %{"audit" => org_audit})
    setting!("mission-gold-a", "cadence.configuration", 1, 4, %{})
    setting!("mission-gold-a", governance, 1, 5, %{"audit" => mission_audit})
    setting!("mission-gold-a", governance, 2, 5, %{})
    setting!("mission-gold-b", governance, 1, 6, %{"migration" => %{"governance_kept" => true}})
    setting!("mission-gold-b", "cadence.pass_review", 1, 7, %{"migration" => %{}})
    setting!("mission-gold-c", "cadence.pass_review", 1, 8, %{})
  end

  defp setting!(mission, section, version, minute, extra) do
    Repo.insert!(
      SettingsRow.changeset(%{
        revision_id: "gold-settings-#{mission}-#{section}-#{version}",
        organization_id: @org,
        scope_key: if(mission, do: "mission:#{mission}", else: "organization"),
        section_id: section,
        version: version,
        document: Map.merge(%{"value" => %{}, "allow_override" => true}, extra),
        actor_id: "gold-mira",
        actor_name: "x"
      })
    )
    |> Ecto.Changeset.change(inserted_at: at(minute))
    |> Repo.update!()
  end

  defp dashboards do
    for {mission, name} <- [
          {"mission-gold-a", "Ops wall"},
          {"mission-gold-a", "Power"},
          {"mission-gold-b", "Link"}
        ] do
      {:ok, _} =
        Documents.persist(@org, %Document{
          dashboard_id: "dash-gold-#{name}",
          organization_id: @org,
          mission_id: mission,
          name: name,
          description: nil,
          metadata: %{},
          placements: []
        })
    end

    :ok = Documents.archive(@org, "mission-gold-a", "dash-gold-Power", actor_id: "gold-mira")

    # The lifecycle events are made now with generated ids: normalized.
    for {mission, action, n} <- [
          {"mission-gold-a", :playlist_created, 1},
          {"mission-gold-a", :library_item_retired, 2},
          {"mission-gold-c", :snapshot_deleted, 3}
        ] do
      {:ok, _} =
        %{
          event_id: "operational_event:dashboard_config_change:gold-#{n}",
          organization_id: @org,
          mission_id: mission,
          occurred_at: at(60 + n),
          recorded_at: at(60 + n),
          effective_at: at(60 + n),
          category: :dashboard,
          kind: :dashboard_config_changed,
          severity: :info,
          actor: %{kind: :user, id: "gold-mira", display_name: "Mira K."},
          causality: %{
            source_record_kind: :dashboard_config_change,
            source_record_id: "gold-#{n}"
          },
          payload: %{
            action: action,
            target_kind: "thing",
            target_id: "thing-#{n}",
            label: "Thing #{n}"
          }
        }
        |> Event.new()
        |> OperationalEvents.persist_event()
    end
  end

  defp at(minute), do: DateTime.add(@base, minute * 60, :second)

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

  # --- normalization -------------------------------------------------------------------------

  defp normalize(entries) do
    entries =
      Enum.map(entries, &Map.update!(&1, :event, fn event -> Map.delete(event, :mission_id) end))

    ranks = ranks(entries)
    {dump, _ids} = Enum.map_reduce(entries, %{}, &entry(&1, ranks, &2))
    dump
  end

  defp ranks(entries) do
    entries
    |> Enum.map(& &1.event.at)
    |> Enum.uniq()
    |> Enum.sort(DateTime)
    |> Enum.with_index(1)
    |> Map.new()
  end

  defp entry(entry, ranks, ids) do
    micros =
      Map.new(ranks, fn {at, rank} ->
        {Integer.to_string(DateTime.to_unix(at, :microsecond)), rank}
      end)

    {key, ids} = text(entry.key, micros, ids)
    {event, ids} = value(entry.event, micros, ranks, ids)
    {Map.merge(entry, %{key: key, event: event}), ids}
  end

  defp value(%DateTime{} = at, _micros, ranks, ids), do: {{:t, Map.fetch!(ranks, at)}, ids}

  defp value(binary, micros, _ranks, ids) when is_binary(binary), do: text(binary, micros, ids)

  defp value(%{} = map, micros, ranks, ids) do
    {pairs, ids} =
      Enum.map_reduce(Enum.sort(Map.to_list(map)), ids, fn {k, v}, ids ->
        {v, ids} = value(v, micros, ranks, ids)
        {{k, v}, ids}
      end)

    {Map.new(pairs), ids}
  end

  defp value(list, micros, ranks, ids) when is_list(list),
    do: Enum.map_reduce(list, ids, &value(&1, micros, ranks, &2))

  defp value(other, _micros, _ranks, ids), do: {other, ids}

  @uuid ~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|dashboard_lifecycle_event_\w+|acev_\w+|plev_\w+/
  @micro ~r/\d{15,}/

  defp text(text, micros, ids) do
    text = Regex.replace(@micro, text, fn run -> "t#{Map.get(micros, run, "?")}" end)

    Regex.scan(@uuid, text)
    |> List.flatten()
    |> Enum.reduce({text, ids}, fn uuid, {text, ids} ->
      ids = Map.put_new(ids, uuid, "<id #{map_size(ids) + 1}>")
      {String.replace(text, uuid, Map.fetch!(ids, uuid)), ids}
    end)
  end
end
