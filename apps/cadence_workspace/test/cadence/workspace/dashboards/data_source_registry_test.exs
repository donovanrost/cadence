defmodule Cadence.Workspace.Dashboards.DataSourceRegistryTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Contribution.Dashboards.PlannedSourceRequest
  alias Cadence.Workspace.Dashboards.{DashboardAction, DataSourceRegistry, ResolvedSourceBinding}

  alias Cadence.DataConnections.SourceHealth.Contracts.{SourceHealthEvent, SourceHealthStatus}

  alias Cadence.Flight.DataSources.{DataBinding, DataSource}

  test "resolves default flight telemetry binding to managed QuestDB source" do
    request = source_request()

    assert {:ok, %ResolvedSourceBinding{} = resolved} = DataSourceRegistry.resolve(request)
    assert resolved.binding.binding_id == "default_flight_telemetry"
    assert resolved.binding.realm == :flight
    assert resolved.binding.logical_source == :telemetry
    assert resolved.data_source.data_source_id == "managed_questdb_primary"
    assert resolved.data_source.kind == :managed_tsdb
    assert resolved.data_source.isolation_level == :shared
  end

  test "resolves default flight limits binding to managed limits projection source" do
    request = source_request(logical_source: :limits, sampling: %{mode: :latest_state})

    assert {:ok, %ResolvedSourceBinding{} = resolved} = DataSourceRegistry.resolve(request)
    assert resolved.binding.binding_id == "default_flight_limits"
    assert resolved.binding.realm == :flight
    assert resolved.binding.logical_source == :limits
    assert resolved.binding.dataset == "semantic_latest_alarm_states"
    assert resolved.data_source.data_source_id == "managed_limits_projection"
    assert resolved.data_source.kind == :projection
    assert resolved.data_source.adapter == Cadence.Workspace.Dashboards.Sources.Limits
    assert resolved.data_source.isolation_level == :shared
  end

  test "resolves default flight operational observables binding" do
    request =
      source_request(
        logical_source: :operational_observables,
        observables: [],
        sampling: %{mode: :constellation_health}
      )

    assert {:ok, %ResolvedSourceBinding{} = resolved} = DataSourceRegistry.resolve(request)
    assert resolved.binding.binding_id == "default_flight_operational_observables"
    assert resolved.binding.realm == :flight
    assert resolved.binding.logical_source == :operational_observables
    assert resolved.binding.dataset == "operational_observables"
    assert resolved.data_source.data_source_id == "managed_operational_observables"
    assert resolved.data_source.kind == :projection

    assert resolved.data_source.adapter ==
             Cadence.Workspace.Dashboards.Sources.OperationalObservables

    assert resolved.data_source.isolation_level == :shared
  end

  test "resolves default flight events binding to managed event projection source" do
    request =
      source_request(
        logical_source: :events,
        observables: [],
        sampling: %{mode: :event_history}
      )

    assert {:ok, %ResolvedSourceBinding{} = resolved} = DataSourceRegistry.resolve(request)
    assert resolved.binding.binding_id == "default_flight_events"
    assert resolved.binding.realm == :flight
    assert resolved.binding.logical_source == :events
    assert resolved.binding.dataset == "mission_events"
    assert resolved.data_source.data_source_id == "managed_events_projection"
    assert resolved.data_source.kind == :projection
    assert resolved.data_source.adapter == Cadence.Workspace.Dashboards.Sources.Events
    assert resolved.data_source.isolation_level == :shared
  end

  test "selects the most specific organization and mission binding" do
    bindings = [
      binding("default", nil, nil, "managed_questdb_primary", 0),
      binding("org", "org-1", nil, "org-questdb", 0),
      binding("mission", "org-1", "mission-1", "mission-questdb", 0)
    ]

    data_sources = [
      data_source("managed_questdb_primary", :shared),
      data_source("org-questdb", :org_isolated),
      data_source("mission-questdb", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: data_sources,
               data_bindings: bindings
             )

    assert resolved.binding.binding_id == "mission"
    assert resolved.data_source.data_source_id == "mission-questdb"
    assert resolved.data_source.isolation_level == :mission_isolated
  end

  test "uses priority within the same binding specificity" do
    bindings = [
      binding("secondary", "org-1", "mission-1", "secondary", 10),
      binding("primary", "org-1", "mission-1", "primary", 0)
    ]

    data_sources = [
      data_source("secondary", :mission_isolated),
      data_source("primary", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: data_sources,
               data_bindings: bindings
             )

    assert resolved.binding.binding_id == "primary"
    assert resolved.data_source.data_source_id == "primary"
  end

  test "skips current binding candidates with fresh unavailable source health" do
    bindings = [
      binding("primary", "org-1", "mission-1", "primary", 0),
      binding("secondary", "org-1", "mission-1", "secondary", 10)
    ]

    data_sources = [
      data_source("primary", :mission_isolated),
      data_source("secondary", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: data_sources,
               data_bindings: bindings,
               source_health_statuses: [
                 source_health_status("primary", :unavailable, :source_connection_failed)
               ],
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert resolved.binding.binding_id == "secondary"
    assert resolved.data_source.data_source_id == "secondary"
    assert resolved.source_selection.eligible_candidate_count == 1

    assert [
             %{
               binding_id: "primary",
               decision: :rejected,
               reasons: [:source_unavailable],
               source_health: :unavailable,
               source_health_reason: :source_connection_failed,
               source_health_freshness: :fresh
             },
             %{binding_id: "secondary", decision: :selected}
           ] = resolved.source_selection.candidates
  end

  test "allows current bindings when unavailable source health is stale" do
    bindings = [
      binding("primary", "org-1", "mission-1", "primary", 0),
      binding("secondary", "org-1", "mission-1", "secondary", 10)
    ]

    data_sources = [
      data_source("primary", :mission_isolated),
      data_source("secondary", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: data_sources,
               data_bindings: bindings,
               source_health_statuses: [
                 source_health_status("primary", :unavailable, :source_connection_failed,
                   observed_at: ~U[2026-06-21 12:00:00Z],
                   last_seen_at: ~U[2026-06-21 12:00:00Z]
                 )
               ],
               source_health_freshness: %{default_max_age_ms: 1_000},
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert resolved.binding.binding_id == "primary"

    assert [
             %{
               binding_id: "primary",
               decision: :selected,
               reasons: [],
               source_health: :unknown,
               source_health_reason: :source_health_stale,
               source_health_freshness: :stale,
               raw_source_health: :unavailable,
               raw_source_health_reason: :source_connection_failed
             },
             %{binding_id: "secondary", decision: :not_selected, reasons: [:lower_priority]}
           ] = resolved.source_selection.candidates
  end

  test "returns source unavailable warning when every matching current candidate is unavailable" do
    assert {:error, warning} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: [data_source("primary", :mission_isolated)],
               data_bindings: [binding("primary", "org-1", "mission-1", "primary", 0)],
               source_health_statuses: [
                 source_health_status("primary", :unavailable, :source_connection_failed)
               ],
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert warning.code == :source_unavailable
    assert warning.severity == :error
    assert warning.details.binding_id == "primary"
    assert warning.details.data_source_id == "primary"
    assert warning.details.source_health == :unavailable
    assert warning.details.source_health_reason == :source_connection_failed
    assert warning.details.source_health_freshness == :fresh
    assert warning.details.source_selection.eligible_candidate_count == 0
  end

  test "readiness policy can block degraded current binding candidates" do
    bindings = [
      binding("primary", "org-1", "mission-1", "primary", 0),
      binding("secondary", "org-1", "mission-1", "secondary", 10)
    ]

    data_sources = [
      data_source("primary", :mission_isolated),
      data_source("secondary", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: data_sources,
               data_bindings: bindings,
               source_health_statuses: [
                 source_health_status("primary", :degraded, :source_schema_probe_failed)
               ],
               source_readiness_policy: [
                 policy_id: :strict_ops,
                 block_source_health: [:unavailable, :degraded],
                 block_freshness: [:fresh]
               ],
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert resolved.binding.binding_id == "secondary"

    assert resolved.source_selection.source_readiness_policy == %{
             policy_id: :strict_ops,
             block_source_health: [:unavailable, :degraded],
             block_freshness: [:fresh],
             block_connection_test: [:failed, :blocked]
           }

    assert [
             %{
               binding_id: "primary",
               decision: :rejected,
               reasons: [:source_degraded],
               source_readiness_policy_id: :strict_ops,
               source_health: :degraded,
               source_health_reason: :source_schema_probe_failed,
               source_health_freshness: :fresh
             },
             %{binding_id: "secondary", decision: :selected}
           ] = resolved.source_selection.candidates
  end

  test "readiness policy can require known source health before selection" do
    bindings = [
      binding("primary", "org-1", "mission-1", "primary", 0),
      binding("secondary", "org-1", "mission-1", "secondary", 10)
    ]

    data_sources = [
      data_source("primary", :mission_isolated),
      data_source("secondary", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: data_sources,
               data_bindings: bindings,
               source_health_statuses: [
                 source_health_status("secondary", :healthy, :source_probe_succeeded)
               ],
               source_readiness_policy: %{
                 "policy_id" => "known-health-required",
                 "block_source_health" => ["unknown"],
                 "block_freshness" => ["missing"]
               },
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert resolved.binding.binding_id == "secondary"

    assert resolved.source_selection.source_readiness_policy == %{
             policy_id: "known_health_required",
             block_source_health: [:unknown],
             block_freshness: [:missing],
             block_connection_test: [:failed, :blocked]
           }

    assert [
             %{
               binding_id: "primary",
               decision: :rejected,
               reasons: [:source_health_unknown],
               source_readiness_policy_id: "known_health_required",
               source_health: :unknown,
               source_health_reason: :source_health_missing,
               source_health_freshness: :missing
             },
             %{binding_id: "secondary", decision: :selected}
           ] = resolved.source_selection.candidates
  end

  test "readiness policy can block candidates with failed connection tests" do
    bindings = [
      binding("primary", "org-1", "mission-1", "primary", 0),
      binding("secondary", "org-1", "mission-1", "secondary", 10)
    ]

    data_sources = [
      data_source("primary", :mission_isolated),
      data_source("secondary", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: data_sources,
               data_bindings: bindings,
               source_health_statuses: [
                 source_health_status("primary", :healthy, :source_probe_succeeded,
                   payload: %{
                     connection_test_result: "failed",
                     connection_test_kind: "adapter_io",
                     connection_test_message: "Adapter connection test failed."
                   }
                 )
               ],
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert resolved.binding.binding_id == "secondary"

    assert [
             %{
               binding_id: "primary",
               decision: :rejected,
               reasons: [:connection_test_failed],
               source_readiness_policy_id: :default,
               source_health: :healthy,
               source_health_reason: :source_probe_succeeded,
               source_health_freshness: :fresh,
               connection_test_result: "failed",
               connection_test_kind: "adapter_io",
               connection_test_message: "Adapter connection test failed."
             },
             %{binding_id: "secondary", decision: :selected}
           ] = resolved.source_selection.candidates
  end

  test "strict degraded readiness policy returns source degraded warning when no source is ready" do
    assert {:error, warning} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: [data_source("primary", :mission_isolated)],
               data_bindings: [binding("primary", "org-1", "mission-1", "primary", 0)],
               source_health_statuses: [
                 source_health_status("primary", :degraded, :source_schema_probe_failed)
               ],
               source_readiness_policy: [
                 policy_id: :strict_ops,
                 block_source_health: [:unavailable, :degraded],
                 block_freshness: [:fresh]
               ],
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert warning.code == :source_degraded
    assert warning.severity == :error
    assert warning.details.binding_id == "primary"
    assert warning.details.data_source_id == "primary"
    assert warning.details.source_health == :degraded
    assert warning.details.source_health_reason == :source_schema_probe_failed
    assert warning.details.source_health_freshness == :fresh
  end

  test "source-health readiness warnings carry source context and actions" do
    scenarios = [
      %{
        code: :source_unavailable,
        status: source_health_status("primary", :unavailable, :source_connection_failed),
        reasons: [:source_unavailable],
        source_health: :unavailable,
        source_health_reason: :source_connection_failed,
        opts: []
      },
      %{
        code: :source_degraded,
        status: source_health_status("primary", :degraded, :source_schema_probe_failed),
        reasons: [:source_degraded],
        source_health: :degraded,
        source_health_reason: :source_schema_probe_failed,
        opts: [
          source_readiness_policy: [
            policy_id: :strict_ops,
            block_source_health: [:unavailable, :degraded],
            block_freshness: [:fresh]
          ]
        ]
      },
      %{
        code: :source_connection_failed,
        status:
          source_health_status("primary", :healthy, :source_probe_succeeded,
            payload: %{
              connection_test_result: "failed",
              connection_test_kind: "adapter_io",
              connection_test_message: "Adapter connection test failed."
            }
          ),
        reasons: [:connection_test_failed],
        source_health: :healthy,
        source_health_reason: :source_probe_succeeded,
        connection_test_result: "failed",
        connection_test_kind: "adapter_io",
        connection_test_message: "Adapter connection test failed.",
        opts: []
      }
    ]

    for scenario <- scenarios do
      assert {:error, warning} =
               DataSourceRegistry.resolve(
                 source_request(),
                 Keyword.merge(
                   [
                     data_sources: [data_source("primary", :mission_isolated)],
                     data_bindings: [binding("primary", "org-1", "mission-1", "primary", 0)],
                     source_health_statuses: [scenario.status],
                     now: ~U[2026-06-21 12:00:10Z]
                   ],
                   scenario.opts
                 )
               )

      assert warning.code == scenario.code
      assert warning.severity == :error
      assert warning.scope == :dashboard

      assert warning.details.binding_id == "primary"
      assert warning.details.data_source_id == "primary"
      assert warning.details.source_health == scenario.source_health
      assert warning.details.source_health_reason == scenario.source_health_reason
      assert warning.details.source_health_freshness == :fresh
      assert warning.details.connection_test_result == Map.get(scenario, :connection_test_result)
      assert warning.details.connection_test_kind == Map.get(scenario, :connection_test_kind)

      assert warning.details.connection_test_message ==
               Map.get(scenario, :connection_test_message)

      assert %{
               eligible_candidate_count: 0,
               candidates: [%{binding_id: "primary", reasons: reasons}]
             } = warning.details.source_selection

      assert reasons == scenario.reasons

      assert_source_health_warning_actions(warning.details, scenario)
    end
  end

  test "uses explicit source binding context before priority selection" do
    bindings = [
      binding("primary", "org-1", "mission-1", "primary", 0),
      binding("rehearsal", "org-1", "mission-1", "rehearsal", 10)
    ]

    data_sources = [
      data_source("primary", :mission_isolated),
      data_source("rehearsal", :mission_isolated)
    ]

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(
               source_request(data_context: %{realm: :flight, source_binding_id: "rehearsal"}),
               data_sources: data_sources,
               data_bindings: bindings
             )

    assert resolved.binding.binding_id == "rehearsal"
    assert resolved.data_source.data_source_id == "rehearsal"
  end

  test "defaults replay-run source requests to replay realm instead of flight" do
    replay_binding = %DataBinding{
      binding("replay-binding", "org-1", "mission-1", "replay-tsdb", 0)
      | realm: :replay,
        dataset: "replay"
    }

    flight_binding = binding("flight-binding", "org-1", "mission-1", "flight-tsdb", 0)

    assert {:ok, resolved} =
             DataSourceRegistry.resolve(
               source_request(
                 data_context: %{},
                 time_context: %{mode: :replay_run, replay_run_id: "replay-run-1"}
               ),
               data_sources: [
                 data_source("flight-tsdb", :mission_isolated),
                 data_source("replay-tsdb", :mission_isolated)
               ],
               data_bindings: [flight_binding, replay_binding]
             )

    assert resolved.realm == :replay
    assert resolved.dataset == "replay"
    assert resolved.binding.binding_id == "replay-binding"

    assert %{
             requested_realm: :replay,
             requested_time_mode: :replay_run,
             replay_run_id: "replay-run-1",
             selected_source_binding_id: "replay-binding",
             selected_data_source_id: "replay-tsdb"
           } = resolved.source_selection
  end

  test "requires a replay run id for replay-run source requests" do
    assert {:error, warning} =
             DataSourceRegistry.resolve(
               source_request(data_context: %{}, time_context: %{mode: :replay_run})
             )

    assert warning.code == :missing_replay_run_id
    assert warning.severity == :error
    assert warning.message == "Replay source requests require a replay run id"
    assert warning.details.time_mode == :replay_run
    assert warning.details.requested_time_mode == :replay_run
    assert warning.details.realm == :replay

    assert_warning_actions(warning.details, %{
      "logical_source" => "telemetry",
      "realm" => "replay",
      "time_mode" => "replay_run"
    })
  end

  test "rejects replay-run requests that explicitly select flight realm" do
    assert {:error, warning} =
             DataSourceRegistry.resolve(
               source_request(
                 data_context: %{realm: :flight},
                 time_context: %{mode: :replay_run, replay_run_id: "replay-run-1"}
               )
             )

    assert warning.code == :replay_source_required
    assert warning.severity == :error
    assert warning.message == "Replay source requests require a replay realm"
    assert warning.details.realm == :flight
    assert warning.details.replay_run_id == "replay-run-1"

    assert_warning_actions(warning.details, %{
      "logical_source" => "telemetry",
      "realm" => "flight",
      "time_mode" => "replay_run",
      "replay_run_id" => "replay-run-1"
    })
  end

  test "returns replay-specific warning when no replay source binding matches" do
    assert {:error, warning} =
             DataSourceRegistry.resolve(
               source_request(
                 data_context: %{},
                 time_context: %{mode: :replay_run, replay_run_id: "replay-run-1"}
               ),
               data_sources: [data_source("flight-tsdb", :mission_isolated)],
               data_bindings: [binding("flight-binding", "org-1", "mission-1", "flight-tsdb", 0)]
             )

    assert warning.code == :missing_replay_source_binding
    assert warning.severity == :error
    assert warning.message == "No replay source binding matches request"
    assert warning.details.replay_run_id == "replay-run-1"

    assert %{
             requested_realm: :replay,
             requested_time_mode: :replay_run,
             replay_run_id: "replay-run-1",
             candidate_count: 1,
             eligible_candidate_count: 0,
             candidates: [
               %{
                 binding_id: "flight-binding",
                 decision: :rejected,
                 reasons: [:realm_mismatch]
               }
             ]
           } = warning.details.source_selection

    assert_warning_actions(warning.details, %{
      "logical_source" => "telemetry",
      "realm" => "replay",
      "time_mode" => "replay_run",
      "replay_run_id" => "replay-run-1"
    })
  end

  test "replay source readiness warning actions preserve replay run context" do
    replay_binding = %DataBinding{
      binding("replay-binding", "org-1", "mission-1", "replay-tsdb", 0)
      | realm: :replay,
        dataset: "replay"
    }

    assert {:error, warning} =
             DataSourceRegistry.resolve(
               source_request(
                 data_context: %{},
                 time_context: %{mode: :replay_run, replay_run_id: "replay-run-1"}
               ),
               data_sources: [data_source("replay-tsdb", :mission_isolated)],
               data_bindings: [replay_binding],
               source_health_statuses: [
                 source_health_status("replay-tsdb", :unavailable, :replay_source_failed,
                   source_binding_id: "replay-binding",
                   realm: :replay,
                   dataset: "replay",
                   replay_run_id: "replay-run-1"
                 )
               ],
               now: ~U[2026-06-21 12:00:10Z]
             )

    assert warning.code == :source_unavailable
    assert warning.details.replay_run_id == "replay-run-1"
    assert warning.details.source_health_reason == :replay_source_failed

    assert_warning_actions(warning.details, %{
      "logical_source" => "telemetry",
      "data_source_id" => "replay-tsdb",
      "source_binding_id" => "replay-binding",
      "realm" => "replay",
      "time_mode" => "replay_run",
      "replay_run_id" => "replay-run-1"
    })
  end

  test "returns structured warning for missing source binding" do
    request = source_request(data_context: %{realm: :rehearsal})

    assert {:error, warning} =
             DataSourceRegistry.resolve(request, data_sources: [], data_bindings: [])

    assert warning.code == :missing_source_binding
    assert warning.severity == :error

    details = Map.delete(warning.details, :actions)

    assert Map.take(details, [
             :source_request_id,
             :organization_id,
             :mission_id,
             :logical_source,
             :realm,
             :requested_realm
           ]) == %{
             source_request_id: "source-request-1",
             organization_id: "org-1",
             mission_id: "mission-1",
             logical_source: :telemetry,
             realm: :rehearsal,
             requested_realm: :rehearsal
           }

    assert details.source_selection == %{
             strategy: :current_binding,
             source_readiness_policy: %{
               policy_id: :default,
               block_source_health: [:unavailable],
               block_freshness: [:fresh],
               block_connection_test: [:failed, :blocked]
             },
             logical_source: :telemetry,
             requested_realm: :rehearsal,
             candidate_count: 0,
             eligible_candidate_count: 0,
             candidates: []
           }

    assert_warning_actions(warning.details, %{
      "logical_source" => "telemetry",
      "realm" => "rehearsal"
    })
  end

  test "returns structured warning for binding that references an unknown data source" do
    assert {:error, warning} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: [],
               data_bindings: [binding("broken", "org-1", "mission-1", "missing", 0)]
             )

    assert warning.code == :missing_data_source

    details = Map.delete(warning.details, :actions)

    assert Map.take(details, [
             :source_request_id,
             :binding_id,
             :data_source_id,
             :requested_realm
           ]) == %{
             source_request_id: "source-request-1",
             binding_id: "broken",
             data_source_id: "missing",
             requested_realm: :flight
           }

    assert %{
             strategy: :current_binding,
             selected_source_binding_id: "broken",
             candidates: [%{binding_id: "broken", decision: :selected}]
           } = details.source_selection

    assert_warning_actions(warning.details, %{
      "data_source_id" => "missing",
      "source_binding_id" => "broken"
    })
  end

  test "returns structured warning for binding that references a disabled data source" do
    disabled_source = %DataSource{
      data_source("disabled-questdb", :mission_isolated)
      | organization_id: "org-1",
        mission_id: "mission-1",
        status: :disabled,
        disabled_at: ~U[2026-06-21 19:00:00Z]
    }

    assert {:error, warning} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: [disabled_source],
               data_bindings: [
                 binding("disabled-binding", "org-1", "mission-1", "disabled-questdb", 0)
               ]
             )

    assert warning.code == :disabled_data_source
    assert warning.severity == :error

    details = Map.delete(warning.details, :actions)

    assert Map.take(details, [
             :source_request_id,
             :binding_id,
             :data_source_id,
             :source_status,
             :disabled_at,
             :requested_realm
           ]) == %{
             source_request_id: "source-request-1",
             binding_id: "disabled-binding",
             data_source_id: "disabled-questdb",
             source_status: :disabled,
             disabled_at: ~U[2026-06-21 19:00:00Z],
             requested_realm: :flight
           }

    assert %{
             strategy: :current_binding,
             selected_source_binding_id: "disabled-binding",
             selected_data_source_id: "disabled-questdb",
             selected_data_source_status: :disabled,
             candidates: [%{binding_id: "disabled-binding", decision: :selected}]
           } = details.source_selection

    assert_warning_actions(warning.details, %{
      "data_source_id" => "disabled-questdb",
      "source_binding_id" => "disabled-binding"
    })
  end

  test "returns structured warning before dispatching unsafe BYO source configuration" do
    assert {:error, warning} =
             DataSourceRegistry.resolve(source_request(),
               data_sources: [
                 %DataSource{
                   data_source_id: "unsafe-customer-questdb",
                   owner: :customer,
                   kind: :byo_tsdb,
                   adapter: Cadence.Workspace.Dashboards.Sources.Telemetry,
                   organization_id: "org-1",
                   isolation_level: :customer_owned,
                   metadata: %{connection: %{api_key: "plaintext"}}
                 }
               ],
               data_bindings: [
                 binding(
                   "unsafe-customer-binding",
                   "org-1",
                   "mission-1",
                   "unsafe-customer-questdb",
                   0
                 )
               ]
             )

    assert warning.code == :invalid_data_source_configuration
    assert warning.severity == :error
    assert warning.details.binding_id == "unsafe-customer-binding"
    assert warning.details.data_source_id == "unsafe-customer-questdb"

    assert %{field: :credentials_ref, message: "must be set for BYO TSDB data sources"} in warning.details.errors

    assert %{
             field: :metadata,
             message: "must not embed credentials or secrets; use credentials_ref"
           } in warning.details.errors
  end

  defp source_request(overrides \\ []) do
    attrs =
      %{
        request_id: "source-request-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        logical_source: :telemetry,
        observables: ["HK.counter"],
        data_context: %{realm: :flight},
        sampling: %{mode: :raw_series}
      }

    struct!(PlannedSourceRequest, Keyword.merge(Map.to_list(attrs), overrides))
  end

  defp binding(binding_id, organization_id, mission_id, data_source_id, priority) do
    %DataBinding{
      binding_id: binding_id,
      organization_id: organization_id,
      mission_id: mission_id,
      realm: :flight,
      logical_source: :telemetry,
      data_source_id: data_source_id,
      dataset: binding_id,
      priority: priority
    }
  end

  defp data_source(data_source_id, isolation_level) do
    data_source = %DataSource{
      data_source_id: data_source_id,
      adapter: Cadence.Workspace.Dashboards.Sources.Telemetry,
      isolation_level: isolation_level
    }

    case isolation_level do
      :org_isolated ->
        %DataSource{data_source | organization_id: "org-1"}

      :mission_isolated ->
        %DataSource{data_source | organization_id: "org-1", mission_id: "mission-1"}

      _other ->
        data_source
    end
  end

  defp source_health_status(data_source_id, source_health, reason, opts \\ []) do
    observed_at = Keyword.get(opts, :observed_at, ~U[2026-06-21 12:00:00Z])
    last_seen_at = Keyword.get(opts, :last_seen_at, observed_at)
    payload = Keyword.get(opts, :payload, %{})

    %SourceHealthStatus{
      source_health_key:
        SourceHealthEvent.source_health_key(%{
          organization_id: "org-1",
          mission_id: "mission-1",
          logical_source: :telemetry,
          data_source_id: data_source_id,
          source_binding_id: Keyword.get(opts, :source_binding_id),
          realm: Keyword.get(opts, :realm),
          replay_run_id: Keyword.get(opts, :replay_run_id),
          dataset: Keyword.get(opts, :dataset)
        }),
      source_health_event_id: "source-health-event-#{data_source_id}",
      organization_id: "org-1",
      mission_id: "mission-1",
      logical_source: :telemetry,
      data_source_id: data_source_id,
      source_binding_id: Keyword.get(opts, :source_binding_id),
      realm: Keyword.get(opts, :realm),
      replay_run_id: Keyword.get(opts, :replay_run_id),
      dataset: Keyword.get(opts, :dataset),
      source_health: source_health,
      reason: reason,
      observed_at: observed_at,
      last_seen_at: last_seen_at,
      transition_count: 1,
      payload: payload
    }
  end

  defp assert_warning_actions(details, source_query) do
    assert actions = details.actions

    assert Enum.any?(actions, fn
             %DashboardAction{target: :source_health, kind: :invoke, source: :warning} = action ->
               action_query_contains?(action, source_query)

             _other ->
               false
           end)

    assert Enum.any?(actions, fn
             %DashboardAction{target: :source_inventory, kind: :invoke, source: :warning} = action ->
               action_query_contains?(action, source_query)

             _other ->
               false
           end)

    assert Enum.any?(actions, fn
             %DashboardAction{
               target: :telemetry_explore,
               kind: :invoke,
               source: :warning,
               query: %{"point_id" => "HK.counter"}
             } ->
               true

             _other ->
               false
           end)
  end

  defp action_query_contains?(%DashboardAction{query: query}, expected) do
    Map.take(query, Map.keys(expected)) == expected
  end

  defp assert_source_health_warning_actions(details, scenario) do
    assert actions = details.actions

    for target <- [:source_health, :source_inventory] do
      assert Enum.any?(actions, &source_health_warning_action?(&1, target, details))
    end

    if Map.has_key?(scenario, :connection_test_result) do
      assert Enum.any?(actions, &connection_test_action?(&1, scenario))
    end
  end

  defp source_health_warning_action?(
         %DashboardAction{target: target, kind: :invoke, source: :warning} = action,
         expected_target,
         details
       ) do
    target == expected_target and action.route == nil and
      source_health_warning_context?(action, details) and
      source_health_warning_query?(action, details)
  end

  defp source_health_warning_action?(_action, _target, _details), do: false

  defp source_health_warning_context?(%DashboardAction{context: context}, details) do
    context.source_request_id == details.source_request_id and
      context.logical_source == details.logical_source and
      context.data_source_id == details.data_source_id and
      context.source_binding_id == details.binding_id and
      context.realm == details.realm
  end

  defp source_health_warning_query?(%DashboardAction{query: query}, details) do
    query["logical_source"] == Atom.to_string(details.logical_source) and
      query["data_source_id"] == details.data_source_id and
      query["source_binding_id"] == details.binding_id and
      query["realm"] == Atom.to_string(details.realm)
  end

  defp connection_test_action?(%DashboardAction{target: :source_health, query: query}, scenario) do
    query["connection_test_result"] == scenario.connection_test_result and
      query["connection_test_kind"] == scenario.connection_test_kind and
      query["connection_test_message"] == scenario.connection_test_message
  end

  defp connection_test_action?(_action, _scenario), do: false
end
