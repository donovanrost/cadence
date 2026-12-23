# planes:home root
# Seeds records of six areas together for the organization audit golden test: an integration test (DEC-ORCH-29).
defmodule Cadence.Integration.OrganizationAuditGoldenSeeds do
  @moduledoc """
  R108b: the records the six remaining audit sources read (commanding, alarms, contact plans,
  planning policy, contacts, data sources), for the golden audit test. Rows are written the way
  the owning areas keep them, with fixed ids and times (`at/1` minutes from `base`), over the
  three golden missions (`mission-gold-a`, `-b`, `-c`).
  """

  alias Cadence.Commanding.Queue.CommandRequestRow
  alias Cadence.Commanding.Queue.Groups.{CommandGroupEventRow, CommandGroupRow}

  alias Cadence.ContactPlanning.Plans.Store.{
    ContactPlanApprovalRow,
    ContactPlanRow,
    ContactPlanVersionRow
  }

  alias Cadence.ContactPlanning.PlanningPolicies.Store.{
    FleetPlanningPolicyApprovalRow,
    FleetPlanningPolicyRow,
    FleetPlanningPolicyVersionRow
  }

  alias Cadence.Contacts.Schedule.ContactStore.ContactActionRow
  alias Cadence.DataConnections.DataSources
  alias Cadence.DataConnections.DataSources.Store.DataSourceEventRow
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Flight.DataSources.DataSource
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Alarms.{EpisodeEventRow, EpisodeRow}

  @base ~U[2026-01-01 00:00:00.000000Z]
  @a "mission-gold-a"
  @b "mission-gold-b"

  @mira %{"kind" => "user", "id" => "gold-mira", "name" => "Mira K."}
  @kit %{"kind" => "user", "id" => "gold-kit", "name" => "Kit"}

  @spec seed(binary()) :: :ok
  def seed(org) do
    commanding(org)
    alarms(org)
    plans(org)
    policies(org)
    contacts(org)
    data_sources(org)
    :ok
  end

  defp at(minute), do: DateTime.add(@base, minute * 60, :second)

  defp wrap(value), do: JsonDocument.wrap_value(value)

  # --- commanding --------------------------------------------------------------------------

  defp commanding(org) do
    craft(org, @a, "sc-gold-1", "Asteria", "ep-gold-1")
    craft(org, @b, "sc-gold-2", "Borealis", "ep-gold-2")

    group(org, @a, "grp-gold-1", "Mode change", nil, 100)
    group(org, @a, "grp-gold-2", "Heater test", nil, 105)
    group(org, @a, "grp-gold-3", "Heater test again", "grp-gold-2", 110)
    group(org, @b, "grp-gold-4", "Safe mode", nil, 120)

    events = [
      {@a, "grp-gold-1", "submitted", @mira, 100, %{"second_go_required" => true}},
      {@a, "grp-gold-1", "approved", @kit, 101, %{"note" => "Go ahead"}},
      {@a, "grp-gold-1", "member_canceled", @kit, 102,
       %{"command_request_id" => "req-gold-member", "reason" => "Wrong spacecraft"}},
      {@a, "grp-gold-1", "released_on_contact", @kit, 103,
       %{"realized_contact_id" => "realized-gold-gone", "released_entry_ids" => ["e1", "e2"]}},
      {@a, "grp-gold-1", "hold_acknowledged", @mira, 104, %{"key" => "link", "note" => "Seen"}},
      {@a, "grp-gold-2", "submitted", @mira, 105, %{}},
      {@a, "grp-gold-2", "sent_back", @kit, 106, %{"note" => "Add a station"}},
      {@a, "grp-gold-3", "submitted", @mira, 110, %{}},
      {@a, "grp-gold-3", "aborted", @mira, 111, %{"reason" => "Changed plan", "canceled" => 2}},
      {@b, "grp-gold-4", "submitted", @kit, 120, %{}},
      {@b, "grp-gold-4", "rejected", @mira, 121, %{"note" => "Not now"}}
    ]

    Repo.insert_all(
      CommandGroupEventRow,
      for {mission, group, kind, actor, minute, payload} <- events do
        %{
          event_id: "gold-event-#{group}-#{kind}",
          command_group_id: group,
          organization_id: org,
          mission_id: mission,
          kind: kind,
          actor_document: wrap(actor),
          at: at(minute),
          payload_document: wrap(payload)
        }
      end
    )

    members(org)
  end

  defp craft(org, mission, id, name, endpoint) do
    {:ok, _} =
      SpacecraftStore.persist_spacecraft(
        org,
        Spacecraft.new(%{
          spacecraft_id: id,
          organization_id: org,
          mission_id: mission,
          display_name: name
        })
      )

    {:ok, _} =
      Cadence.SourceEndpointFixtures.persist(
        org,
        SourceEndpoint.new(%{
          source_endpoint_id: endpoint,
          organization_id: org,
          mission_id: mission,
          spacecraft_id: id,
          source_ref: "provider/#{endpoint}"
        })
      )
  end

  defp group(org, mission, id, title, sent_back_from, minute) do
    Repo.insert_all(CommandGroupRow, [
      %{
        command_group_id: id,
        organization_id: org,
        mission_id: mission,
        state: "queued",
        title: title,
        sent_back_from: sent_back_from,
        requested_at: at(minute),
        resolved_at: at(minute),
        member_count: 2,
        commands_document: wrap([%{"name" => "SET_MODE", "command_id" => "c1", "position" => 0}]),
        targets_document: wrap([%{"spacecraft_id" => "sc-gold-1"}]),
        inserted_at: at(minute),
        updated_at: at(minute)
      }
    ])
  end

  defp request(org, mission, id, attrs) do
    Map.merge(
      %{
        command_request_id: id,
        organization_id: org,
        mission_id: mission,
        source_endpoint_ref: if(mission == @a, do: "ep-gold-1", else: "ep-gold-2"),
        mission_model_revision_id: "model-gold-1",
        command_id: "c1",
        command_name: "SET_MODE",
        lifecycle_state: "queued",
        requested_at: at(130),
        requested_by_document: wrap(@mira),
        metadata_document: wrap(%{}),
        inserted_at: at(130),
        updated_at: at(130)
      },
      attrs
    )
  end

  defp cancellation(reason, actor, minute),
    do: %{
      "cancellation" => %{
        "reason" => reason,
        "actor" => actor,
        "at" => DateTime.to_iso8601(at(minute))
      }
    }

  defp members(org) do
    system = %{"actor_kind" => "system", "id" => "cadence:expiry"}

    # Every request belongs to a group (`command_group_id` is NOT NULL): the groups' members are
    # what the audit sees.
    Repo.insert_all(
      CommandRequestRow,
      [
        # One operator-canceled member, three archived-spacecraft cancels folded to one line, an
        # expiry in the other mission's group.
        request(org, @a, "req-gold-member", %{
          command_group_id: "grp-gold-1",
          group_target_index: 0,
          group_position: 0,
          lifecycle_state: "canceled",
          command_display_name: "Set mode",
          metadata_document: wrap(cancellation("operator", @kit, 102))
        })
        | for i <- 1..3 do
            request(org, @a, "req-gold-fold-#{i}", %{
              command_group_id: "grp-gold-1",
              group_target_index: i,
              group_position: 0,
              lifecycle_state: "canceled",
              metadata_document: wrap(cancellation("spacecraft_archived", system, 140 + i))
            })
          end
      ] ++
        [
          request(org, @b, "req-gold-b-expired", %{
            command_group_id: "grp-gold-4",
            group_target_index: 0,
            group_position: 0,
            lifecycle_state: "canceled",
            metadata_document: wrap(cancellation("expired", system, 150))
          })
        ]
    )
  end

  # --- alarms ------------------------------------------------------------------------------

  defp alarms(org) do
    episode(org, @a, "ep-alarm-1", "Battery temperature")
    episode(org, @a, "ep-alarm-2", nil)
    episode(org, @b, "ep-alarm-3", "Bus voltage")

    events = [
      {@a, "ep-alarm-1", "raised", nil, 200, %{}},
      {@a, "ep-alarm-1", "acknowledged", @mira, 201, %{}},
      {@a, "ep-alarm-1", "assigned", @mira, 202, %{}},
      {@a, "ep-alarm-1", "note", @kit, 203, %{"note" => "Heater cycling"}},
      {@a, "ep-alarm-2", "handed_off", @kit, 204, %{}},
      {@a, "ep-alarm-2", "unassigned", @mira, 205, %{}},
      {@b, "ep-alarm-3", "acknowledged", @kit, 206, %{}},
      {@b, "ep-alarm-3", "cleared", nil, 207, %{}}
    ]

    Repo.insert_all(
      EpisodeEventRow,
      for {mission, episode, kind, actor, minute, payload} <- events do
        %{
          event_id: "gold-alarm-event-#{episode}-#{kind}",
          episode_id: episode,
          organization_id: org,
          mission_id: mission,
          kind: kind,
          actor: actor,
          at: at(minute),
          payload: payload
        }
      end
    )
  end

  defp episode(org, mission, id, point) do
    Repo.insert_all(EpisodeRow, [
      %{
        episode_id: id,
        organization_id: org,
        mission_id: mission,
        spacecraft_id: if(mission == @a, do: "sc-gold-1", else: "sc-gold-2"),
        spacecraft_scope_id: if(mission == @a, do: "sc-gold-1", else: "sc-gold-2"),
        source: "ground_limit",
        subject_key: "subject-#{id}",
        parameter_ref: "param-#{id}",
        point_name: point,
        source_state: "warning",
        last_observed_at: at(199),
        last_evaluated_at: at(199),
        context: %{},
        severity: "caution",
        peak_severity: "caution",
        state: "active",
        opened_at: at(199),
        inserted_at: at(199),
        updated_at: at(199)
      }
    ])
  end

  # --- contact plans -----------------------------------------------------------------------

  defp plans(org) do
    plan(org, @a, "plan-gold-1", 2)
    plan(org, @b, "plan-gold-2", 1)

    [
      {@a, "plan-gold-1", 1, "rejected", "Gaps over the pole", 300},
      {@a, "plan-gold-1", 2, "approved", nil, 305},
      {@b, "plan-gold-2", 1, "approved", "Fine", 310}
    ]
    |> Enum.each(fn {mission, plan, version, decision, reason, minute} ->
      Repo.insert!(%ContactPlanApprovalRow{
        contact_plan_approval_id: "gold-plan-approval-#{plan}-#{version}",
        organization_id: org,
        mission_id: mission,
        contact_plan_id: plan,
        contact_plan_version: version,
        decision: decision,
        content_sha256: String.duplicate("a", 64),
        reason: reason,
        actor_kind: "user",
        actor_id: "gold-mira",
        actor_document: wrap(@mira),
        decided_at: at(minute),
        exceptions_document: [],
        inserted_at: at(minute)
      })
    end)
  end

  defp plan(org, mission, id, versions) do
    Repo.insert!(%ContactPlanRow{
      contact_plan_id: id,
      organization_id: org,
      mission_id: mission,
      current_version: versions,
      lifecycle_state: "pending_approval",
      created_by: "gold-mira",
      lifecycle_changed_by: "gold-mira",
      lifecycle_changed_at: at(299),
      lifecycle_reason: "",
      inserted_at: at(299),
      updated_at: at(299)
    })

    for version <- 1..versions do
      Repo.insert!(%ContactPlanVersionRow{
        contact_plan_version_id: "#{id}-v#{version}",
        contact_plan_id: id,
        organization_id: org,
        mission_id: mission,
        version: version,
        requirement_refs_document: wrap(%{}),
        planning_run_refs_document: wrap(%{}),
        coverage_document: wrap(%{}),
        conflict_document: wrap(%{}),
        unsatisfied_document: wrap(%{}),
        policy_snapshot_document: wrap(%{}),
        rationale: "",
        content_sha256: String.duplicate("a", 64),
        created_by: "gold-mira",
        created_at: at(299)
      })
    end
  end

  # --- planning policy ---------------------------------------------------------------------

  defp policies(org) do
    policy(org, @a, "policy-gold-a", 2)
    policy(org, @b, "policy-gold-b", 1)

    [
      {@a, "policy-gold-a", 1, "rejected", "Too many passes", 401},
      {@a, "policy-gold-a", 2, "approved", "Better", 403}
    ]
    |> Enum.each(fn {mission, policy, version, decision, reason, minute} ->
      Repo.insert!(%FleetPlanningPolicyApprovalRow{
        fleet_planning_policy_approval_id: "gold-policy-approval-#{policy}-#{version}",
        organization_id: org,
        mission_id: mission,
        fleet_planning_policy_id: policy,
        fleet_planning_policy_version: version,
        decision: decision,
        content_sha256: String.duplicate("b", 64),
        reason: reason,
        actor_user_id: "gold-mira",
        actor_document: wrap(@mira),
        decided_at: at(minute),
        inserted_at: at(minute)
      })
    end)
  end

  defp policy(org, mission, id, versions) do
    Repo.insert!(%FleetPlanningPolicyRow{
      fleet_planning_policy_id: id,
      organization_id: org,
      mission_id: mission,
      current_version: versions,
      lifecycle_state: "draft",
      created_by: "gold-mira",
      lifecycle_changed_by: "gold-mira",
      lifecycle_changed_at: at(399),
      lifecycle_reason: "",
      inserted_at: at(399),
      updated_at: at(399)
    })

    for version <- 1..versions do
      Repo.insert!(%FleetPlanningPolicyVersionRow{
        fleet_planning_policy_version_id: "#{id}-v#{version}",
        fleet_planning_policy_id: id,
        organization_id: org,
        mission_id: mission,
        version: version,
        horizon_document: wrap(%{}),
        scoring_document: wrap(%{}),
        resource_policy_document: wrap(%{}),
        budget_quota_document: wrap(%{}),
        redundancy_document: wrap(%{}),
        automation_repair_document: wrap(%{}),
        content_sha256: String.duplicate("b", 64),
        created_by: if(version == 1, do: "gold-mira", else: "gold-kit"),
        created_at: at(400 + 2 * version - 2),
        reason: "Version #{version} because"
      })
    end
  end

  # --- contacts ----------------------------------------------------------------------------

  defp contacts(org) do
    actions = [
      {@a, "ca-gold-1", "scheduled_contact_canceled", "Antenna fault", @mira, %{}, 500},
      {@a, "ca-gold-2", "realized_contact_ended_early", "Done", @kit, %{}, 501},
      {@a, "ca-gold-3", "scheduled_contact_canceled", "Provider lost the slot", %{},
       %{"cause" => "provider_failed"}, 502},
      {@b, "ca-gold-4", "scheduled_contact_canceled", "Rain", @kit, %{}, 503}
    ]

    Repo.insert_all(
      ContactActionRow,
      for {mission, id, kind, reason, actor, metadata, minute} <- actions do
        %{
          contact_action_id: id,
          organization_id: org,
          mission_id: mission,
          scheduled_contact_id: "sched-#{id}",
          action_kind: kind,
          reason: reason,
          actor_document: wrap(actor),
          metadata_document: wrap(metadata),
          occurred_at: at(minute),
          inserted_at: at(minute)
        }
      end
    )
  end

  # --- data sources ------------------------------------------------------------------------

  defp data_sources(org) do
    for {mission, id} <- [{@a, "ds-gold-a"}, {@b, "ds-gold-b"}] do
      {:ok, _} =
        DataSources.persist_data_source(%DataSource{
          data_source_id: id,
          owner: :customer,
          kind: :managed_tsdb,
          adapter: :telemetry,
          organization_id: org,
          mission_id: mission,
          isolation_level: :mission_isolated,
          capabilities: %{range_scan?: true},
          metadata: %{}
        })
    end

    # The registration events the persist wrote have no person: not audit lines. These two do.
    events = [
      {@a, "ds-gold-a", "changed", "gold-mira", 600},
      {@a, "ds-gold-a", "disabled", "gold-kit", 601},
      {@b, "ds-gold-b", "enabled", "gold-mira", 602}
    ]

    Repo.insert_all(
      DataSourceEventRow,
      for {mission, source, type, actor, minute} <- events do
        %{
          data_source_event_id: "gold-ds-event-#{source}-#{type}",
          data_source_id: source,
          organization_id: org,
          mission_id: mission,
          event_type: type,
          current_status: "active",
          current_owner: "customer",
          current_kind: "managed_tsdb",
          current_isolation_level: "mission_isolated",
          current_capabilities: wrap(%{}),
          current_metadata: wrap(%{}),
          actor_id: actor,
          occurred_at: at(minute),
          payload: wrap(%{}),
          inserted_at: at(minute)
        }
      end
    )
  end
end
