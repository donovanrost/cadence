defmodule Cadence.GroundNetwork.ProviderSchedulingTest do
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures, only: [member_scope: 2]

  import Cadence.ActivationGovernanceFixtures, only: [with_approval_required: 1]

  alias Cadence.Boundary.Ids
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.GroundNetwork.Comms.{RoutingRuleStore, TransportStore}
  alias Cadence.GroundNetwork.ProviderSetup

  alias Cadence.GroundNetwork.Comms.Contracts.{RoutingRule, Transport}

  alias Cadence.Contacts.Bookings.{
    OpportunityCapability,
    ProviderBooking,
    ProviderReservations,
    ScheduleCommands
  }

  alias Cadence.Contacts.Schedule.ContactRuntimeConfig

  alias Cadence.GroundNetwork.ProviderScheduling

  alias Cadence.Fleet.ConfigLabels
  alias Cadence.Fleet.Configuration
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Fleet.Spacecraft
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.GroundNetwork.FleetOpportunitySearch
  alias Cadence.GroundNetwork.ProviderSetup.Contracts.MissionProvider
  alias Cadence.TestSupport.FakeProviderClient

  setup do
    suffix = System.unique_integer([:positive])
    organization_id = "org-provider-scheduling-#{suffix}"
    mission_id = "mission-provider-scheduling-#{suffix}"
    persist_mission_scope(organization_id, mission_id)

    spacecraft = persist_spacecraft(organization_id, mission_id, suffix, "primary")
    _mapping = persist_mapping(organization_id, mission_id, spacecraft, suffix, "SIM-001")
    provider = persist_provider!(organization_id, mission_id, suffix)
    transport = persist_provider_transport!(organization_id, mission_id, provider, suffix)
    rule = persist_rule!(organization_id, mission_id, spacecraft, transport, suffix)

    %{
      organization_id: organization_id,
      mission_id: mission_id,
      spacecraft: spacecraft,
      provider: provider,
      transport: transport,
      rule: rule,
      suffix: suffix
    }
  end

  test "resolves exact Routing Rule, Transport, Provider, and profile versions", context do
    assert {:ok, %{routes: [route], findings: []}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               context.spacecraft.spacecraft_id
             )

    assert route.provider_spacecraft_ref == "SIM-001"
    assert route.routing_rule_id == context.rule.routing_rule_id
    assert route.transport_id == context.transport.transport_id
    assert route.transport_version == context.transport.version
    assert route.provider_id == context.provider.provider_id
    assert route.provider_version == context.provider.version
    assert route.service_profile_ref == %{"id" => "service-downlink", "version" => 3}
    assert route.delivery_profile_ref == %{"id" => "delivery-cadence", "version" => 7}

    starts_at = DateTime.utc_now() |> DateTime.add(120) |> DateTime.truncate(:second)
    ends_at = DateTime.add(starts_at, 3_600)
    opportunity = opportunity(route, starts_at)

    assert {:ok, %{route: searched_route, opportunities: [result]}} =
             ProviderScheduling.search_opportunities(
               context.organization_id,
               context.mission_id,
               route.route_key,
               %{
                 "spacecraft_id" => context.spacecraft.spacecraft_id,
                 "starts_at" => DateTime.to_iso8601(starts_at),
                 "ends_at" => DateTime.to_iso8601(ends_at)
               },
               client: FakeProviderClient,
               on_search: fn params ->
                 assert params["spacecraft_refs"] == ["SIM-001"]
                 assert params["service_profile_ref"] == "service-downlink"
                 refute Map.has_key?(params, "transport_id")
                 refute Map.has_key?(params, "run_id")
               end,
               search_response: {:ok, %{"data" => [opportunity]}}
             )

    assert searched_route.route_key == route.route_key
    assert result["route_key"] == route.route_key
    assert result["delivery_profile_ref"] == "delivery-cadence"
  end

  test "a newer Provider version does not rewrite the route's exact binding", context do
    assert {:ok, newer_provider} =
             ProviderSetup.version_provider(
               context.organization_id,
               context.mission_id,
               context.provider.provider_id,
               %{display_name: "Simulator staging"}
             )

    assert newer_provider.version == context.provider.version + 1

    assert {:ok, %{routes: [route]}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               context.spacecraft.spacecraft_id
             )

    assert route.provider_version == context.provider.version
    assert route.provider_display_name == context.provider.display_name
  end

  # #1191: the provider's name for the spacecraft is read from the route's own endpoint, the
  # managed one its link assignment delivers to and decode binds. Another endpoint of the same
  # spacecraft that happens to carry a reference never stands in for it.
  test "only the route's own endpoint supplies the provider spacecraft reference", context do
    managed = SourceEndpoints.managed_source_endpoint_id(context.spacecraft.spacecraft_id)

    {:ok, _} =
      SourceEndpoints.write_source_ref(
        context.organization_id,
        context.mission_id,
        managed,
        nil
      )

    {:ok, _other} =
      Cadence.SourceEndpointFixtures.persist(
        context.organization_id,
        SourceEndpoint.new(%{
          source_endpoint_id: "other-#{context.suffix}",
          mission_id: context.mission_id,
          spacecraft_id: context.spacecraft.spacecraft_id,
          source_ref: "SIM-OTHER",
          display_name: "Another endpoint"
        })
      )

    assert {:ok, %{routes: [], findings: findings}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               context.spacecraft.spacecraft_id
             )

    assert Enum.any?(findings, &(&1.code == :missing_provider_spacecraft_reference))
  end

  test "new bookings use the reviewed version while old contacts keep their paths", c do
    on_exit(with_approval_required(true))
    author = member_scope(c.organization_id, :organization_admin)
    reviewer = member_scope(c.organization_id, :organization_admin)
    route_v1 = only_route(c)
    assert {:ok, old_booking} = book(c, route_v1)
    old_contact = old_booking.scheduled_contact
    assert old_booking.provider_reservation.transport_version == 1
    assert {:ok, [path_v1]} = ContactRuntimeConfig.resolve_paths(old_contact)

    op = %{
      kind: "transport",
      action: :update,
      entity_id: c.transport.transport_id,
      changes: [%{path: "configuration.listener", value: "shared"}]
    }

    assert {:ok, staged} =
             Configuration.stage(author, c.mission_id, %{summary: "Share downlink"}, [op])

    assert {:ok, %{verdict: :go} = preview} =
             Configuration.preview(author, c.mission_id, staged.change_set_id)

    assert [%{route_count: 1, transport_version: 2}] = preview.effects

    assert %{diffs: [%{fields: [%{note: "Routes on this transport: 1 move to version 2."}]}]} =
             ConfigLabels.preview(c.organization_id, c.mission_id, preview)

    assert only_route(c) == route_v1

    assert {:ok, %{state: :in_review, version: version}} =
             Configuration.submit(author, c.mission_id, staged.change_set_id, %{
               reason: "Share one downlink socket",
               expected_version: staged.version
             })

    assert only_route(c) == route_v1
    assert {:ok, during_review} = book(c, route_v1)
    assert during_review.provider_reservation.transport_version == 1

    assert {:ok, %{state: :applied}} =
             Configuration.review(reviewer, c.mission_id, staged.change_set_id, :approve, %{
               expected_version: version
             })

    route_v2 = only_route(c)
    assert route_v2.transport_version == 2
    assert route_v2.provider_profile_id != route_v1.provider_profile_id
    assert route_v2.path_template_id != route_v1.path_template_id
    assert {:ok, new_booking} = book(c, route_v2)
    assert new_booking.provider_reservation.transport_version == 2
    assert {:ok, [path_v2]} = ContactRuntimeConfig.resolve_paths(new_booking.scheduled_contact)
    assert [%{configuration: %{"listener" => "shared"}}] = path_v2.provider_bindings

    assert {:ok, [^path_v1]} = ContactRuntimeConfig.resolve_paths(old_contact)

    assert {:ok, persisted} =
             ProviderReservations.fetch(
               c.organization_id,
               c.mission_id,
               old_booking.provider_reservation.provider_reservation_id
             )

    assert persisted.transport_version == 1

    assert persisted.request_document["routing"]["path_template_refs"] ==
             old_contact.path_template_refs

    assert {:error, :route_changed} = book(c, route_v1)
  end

  test "an archived transport refuses new bookings using an older route pin", c do
    route = only_route(c)

    assert {:ok, %{lifecycle_state: :archived}} =
             TransportStore.archive_transport(c.organization_id, c.mission_id, route.transport_id)

    assert {:ok, %{routes: [], findings: [%{code: :transport_archived}]}} =
             ProviderScheduling.list_ready_downlink_routes(
               c.organization_id,
               c.mission_id,
               c.spacecraft.spacecraft_id
             )

    assert {:error, :transport_archived} =
             ProviderScheduling.resolve_ready_downlink_route(
               c.organization_id,
               c.mission_id,
               c.spacecraft.spacecraft_id,
               route.route_key
             )

    assert {:error, :transport_archived} = book(c, route)

    assert {:ok, %{transport_version: 1}} =
             RoutingRuleStore.fetch_routing_rule(
               c.organization_id,
               c.mission_id,
               c.rule.routing_rule_id
             )

    assert {:ok, _} =
             RoutingRuleStore.archive_routing_rule(
               c.organization_id,
               c.mission_id,
               c.rule.routing_rule_id
             )

    token =
      OpportunityCapability.sign(%{
        "organization_id" => c.organization_id,
        "mission_id" => c.mission_id,
        "spacecraft_id" => route.spacecraft_id,
        "route_key" => route.route_key,
        "route" => ProviderScheduling.route_evidence(route),
        "opportunity" => opportunity(route, DateTime.utc_now())
      })

    assert {:error, :transport_archived} =
             ScheduleCommands.reservation_identity(
               member_scope(c.organization_id, :member),
               c.mission_id,
               %{"token" => token}
             )
  end

  test "reports spacecraft mapping and Routing Rule readiness separately", context do
    unmapped =
      persist_spacecraft(context.organization_id, context.mission_id, context.suffix, "unmapped")

    assert {:ok, %{routes: [], findings: [%{code: :missing_source_endpoint}]}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               unmapped.spacecraft_id
             )

    unrouted =
      persist_spacecraft(context.organization_id, context.mission_id, context.suffix, "unrouted")

    _mapping =
      persist_mapping(
        context.organization_id,
        context.mission_id,
        unrouted,
        context.suffix,
        "SIM-UNROUTED"
      )

    assert {:ok, %{routes: [], findings: [%{code: :missing_downlink_route}]}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               unrouted.spacecraft_id
             )
  end

  test "direct Transports remain local-only and do not gain provider opportunity search",
       context do
    spacecraft =
      persist_spacecraft(context.organization_id, context.mission_id, context.suffix, "direct")

    _mapping =
      persist_mapping(
        context.organization_id,
        context.mission_id,
        spacecraft,
        context.suffix,
        "SIM-DIRECT"
      )

    {:ok, transport} =
      TransportStore.persist_transport(
        context.organization_id,
        Transport.new(%{
          mission_id: context.mission_id,
          display_name: "Local lab TCP",
          origin: :direct,
          configuration: %{
            "mode" => "listen",
            "expected_peer_addresses" => ["127.0.0.1/32", "::1/128"],
            "direction_capability" => "inbound",
            "host" => "0.0.0.0",
            "port" => 5200,
            "framing_mode" => "fixed_size",
            "frame_size" => 1115,
            "tls_enabled" => false
          }
        })
      )

    _rule =
      persist_rule!(
        context.organization_id,
        context.mission_id,
        spacecraft,
        transport,
        "#{context.suffix}-direct"
      )

    assert {:ok, %{routes: [], findings: findings}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               spacecraft.spacecraft_id
             )

    assert Enum.any?(findings, &(&1.code == :direct_transport_not_provider_schedulable))
  end

  test "rejects invalid windows and mismatched provider opportunities", context do
    assert {:ok, %{routes: [route]}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               context.spacecraft.spacecraft_id
             )

    starts_at = DateTime.utc_now() |> DateTime.add(120) |> DateTime.truncate(:second)
    ends_at = DateTime.add(starts_at, 3_600)

    window = %{
      "spacecraft_id" => context.spacecraft.spacecraft_id,
      "starts_at" => DateTime.to_iso8601(starts_at),
      "ends_at" => DateTime.to_iso8601(ends_at)
    }

    assert {:error, :invalid_opportunity_window} =
             ProviderScheduling.search_opportunities(
               context.organization_id,
               context.mission_id,
               route.route_key,
               %{window | "ends_at" => window["starts_at"]},
               client: FakeProviderClient
             )

    mismatched = opportunity(route, starts_at) |> Map.put("spacecraft_ref", "OTHER")

    assert {:error, {:invalid_provider_opportunity, "opportunity-alpha"}} =
             ProviderScheduling.search_opportunities(
               context.organization_id,
               context.mission_id,
               route.route_key,
               window,
               client: FakeProviderClient,
               search_response: {:ok, %{"data" => [mismatched]}}
             )
  end

  # Providers work in whole seconds. A window with a fractional start went out as written, so a
  # provider could offer a pass starting in that window's first second, which Cadence then refused
  # as starting a fraction of a second early, failing the whole search.
  test "asks providers for a whole-second window and checks offers against the same one",
       context do
    assert {:ok, %{routes: [route]}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               context.spacecraft.spacecraft_id
             )

    second = DateTime.utc_now() |> DateTime.add(120) |> DateTime.truncate(:second)
    starts_at = DateTime.add(second, 400_000, :microsecond)
    ends_at = second |> DateTime.add(3_600) |> DateTime.add(600_000, :microsecond)
    first_whole = DateTime.add(second, 1)
    last_whole = DateTime.add(second, 3_600)

    offer =
      route
      |> opportunity(second)
      |> Map.merge(%{
        "starts_at" => DateTime.to_iso8601(first_whole),
        "ends_at" => DateTime.to_iso8601(last_whole)
      })

    assert {:ok, %{opportunities: [result]}} =
             ProviderScheduling.search_opportunities(
               context.organization_id,
               context.mission_id,
               route.route_key,
               %{
                 "spacecraft_id" => context.spacecraft.spacecraft_id,
                 "starts_at" => DateTime.to_iso8601(starts_at),
                 "ends_at" => DateTime.to_iso8601(ends_at)
               },
               client: FakeProviderClient,
               on_search: fn params ->
                 assert params["starts_at"] == DateTime.to_iso8601(first_whole)
                 assert params["ends_at"] == DateTime.to_iso8601(last_whole)
               end,
               search_response: {:ok, %{"data" => [offer]}}
             )

    assert result["id"] == "opportunity-alpha"

    # A window shorter than a second has no whole second in it.
    assert {:error, :invalid_opportunity_window} =
             ProviderScheduling.search_opportunities(
               context.organization_id,
               context.mission_id,
               route.route_key,
               %{
                 "spacecraft_id" => context.spacecraft.spacecraft_id,
                 "starts_at" => DateTime.to_iso8601(starts_at),
                 "ends_at" =>
                   starts_at |> DateTime.add(300_000, :microsecond) |> DateTime.to_iso8601()
               },
               client: FakeProviderClient
             )
  end

  test "route keys cannot cross organization or mission scope", context do
    assert {:ok, %{routes: [route]}} =
             ProviderScheduling.list_ready_downlink_routes(
               context.organization_id,
               context.mission_id,
               context.spacecraft.spacecraft_id
             )

    assert {:error, :spacecraft_not_found} =
             ProviderScheduling.resolve_ready_downlink_route(
               "another-organization",
               context.mission_id,
               context.spacecraft.spacecraft_id,
               route.route_key
             )
  end

  test "single-route searches clip a started window and refuse a fully ended one", c do
    route = only_route(c)
    second = ~U[2026-11-19 03:38:00Z]
    now = DateTime.add(second, 400_000, :microsecond)
    from = DateTime.add(second, -3_600)
    to = DateTime.add(second, 3_600)

    opts = [
      now: now,
      client: FakeProviderClient,
      search_response: {:ok, %{"data" => []}},
      on_search: fn params ->
        assert params["starts_at"] == "2026-11-19T03:39:01Z"
        assert params["ends_at"] == "2026-11-19T04:38:00Z"
      end
    ]

    window = %{spacecraft_id: route.spacecraft_id, starts_at: from, ends_at: to}

    assert {:ok, %{opportunities: []}} =
             ProviderScheduling.search_opportunities(
               c.organization_id,
               c.mission_id,
               route.route_key,
               window,
               opts
             )

    for {end_at, reason} <- [
          {now, :opportunity_window_in_past},
          {DateTime.add(now, 30), :invalid_opportunity_window}
        ] do
      assert {:error, ^reason} =
               ProviderScheduling.search_opportunities(
                 c.organization_id,
                 c.mission_id,
                 route.route_key,
                 %{window | ends_at: end_at},
                 Keyword.put(opts, :on_search, fn _params -> flunk("searched an empty window") end)
               )
    end
  end

  test "fleet searches clip a started window and preserve the original response keys", c do
    route = only_route(c)
    now = ~U[2026-11-19 03:38:00.400Z]
    from = DateTime.add(now, -3_600)
    live = {from, ~U[2026-11-19 04:38:00.600Z]}
    ended = {from, now}
    provider = c.provider
    test_pid = self()

    assert %{^live => live_results, ^ended => ended_results} =
             FleetOpportunitySearch.search(
               %{live => [route], ended => [route]},
               %{{provider.provider_id, provider.version} => provider},
               1,
               now: now,
               client: FakeProviderClient,
               search_response: {:ok, %{"data" => []}},
               on_search: fn params ->
                 send(test_pid, {:fleet_window, params["starts_at"], params["ends_at"]})
               end
             )

    assert_received {:fleet_window, "2026-11-19T03:39:01Z", "2026-11-19T04:38:00Z"}
    refute_received {:fleet_window, _, _}
    assert {:ok, %{opportunities: []}} = live_results[route.route_key]
    assert {:error, :opportunity_window_in_past} = ended_results[route.route_key]
  end

  test "fleet searches split a truncated simulator page while preserving route evidence",
       context do
    {:ok, %{routes: [first]}} =
      ProviderScheduling.list_ready_downlink_routes(
        context.organization_id,
        context.mission_id,
        context.spacecraft.spacecraft_id
      )

    second = %{first | route_key: "second", provider_spacecraft_ref: "SIM-002"}

    third = %{
      first
      | route_key: "other-delivery",
        delivery_profile_ref: %{"id" => "backup-delivery", "version" => 1}
    }

    from = DateTime.utc_now() |> DateTime.add(120) |> DateTime.truncate(:second)
    to = DateTime.add(from, 3_600)
    test_pid = self()
    by_ref = %{first.provider_spacecraft_ref => first, second.provider_spacecraft_ref => second}
    evidence = %{"orbit_readiness" => %{"status" => "current"}}

    request = fn opts ->
      refs = opts[:json]["spacecraft_refs"]
      send(test_pid, {:provider_search, refs})
      rows = Enum.map(refs, &opportunity(Map.fetch!(by_ref, &1), from))

      {:ok,
       %Req.Response{
         status: 200,
         body: %{
           "data" => Enum.take(rows, 1),
           "meta" => %{
             "truncated" => length(rows) > 1,
             "provider_evidence" => evidence
           }
         }
       }}
    end

    provider = %{context.provider | capabilities_document: search_capabilities()}
    providers = %{{provider.provider_id, provider.version} => provider}
    window = {from, to}

    assert %{^window => results} =
             FleetOpportunitySearch.search(%{window => [first, second, third]}, providers, 2,
               credential_resolver: fn _reference -> {:ok, "test-provider-credential"} end,
               req_request: request
             )

    assert_received {:provider_search, ["SIM-001", "SIM-002"]}
    assert_received {:provider_search, ["SIM-001"]}
    assert_received {:provider_search, ["SIM-002"]}
    refute_received {:provider_search, _}

    assert {:ok, %{opportunities: [primary], provider_evidence: ^evidence}} =
             results[first.route_key]

    assert {:ok, %{opportunities: [backup], provider_evidence: ^evidence}} =
             results[third.route_key]

    assert {:ok, %{opportunities: [%{"spacecraft_ref" => "SIM-002"}]}} =
             results[second.route_key]

    assert primary["spacecraft_ref"] == "SIM-001"
    assert primary["delivery_profile_ref"] == "delivery-cadence"
    assert backup["delivery_profile_ref"] == "backup-delivery"
  end

  test "only providers declaring a multi-spacecraft limit share a request", context do
    {:ok, %{routes: [first]}} =
      ProviderScheduling.list_ready_downlink_routes(
        context.organization_id,
        context.mission_id,
        context.spacecraft.spacecraft_id
      )

    second = %{first | route_key: "second", provider_spacecraft_ref: "SIM-002"}
    from = DateTime.utc_now() |> DateTime.add(120) |> DateTime.truncate(:second)
    windows = %{{from, DateTime.add(from, 3_600)} => [first, second]}
    test_pid = self()

    opts = [
      client: FakeProviderClient,
      on_search: fn params -> send(test_pid, {:provider_search, params["spacecraft_refs"]}) end,
      search_response: {:ok, %{data: [], next_cursor: nil, truncated: false}}
    ]

    provider = context.provider
    key = {provider.provider_id, provider.version}

    FleetOpportunitySearch.search(windows, %{key => provider}, 2, opts)

    assert_received {:provider_search, ["SIM-001"]}
    assert_received {:provider_search, ["SIM-002"]}
    refute_received {:provider_search, _}

    provider = %{provider | capabilities_document: search_capabilities()}
    FleetOpportunitySearch.search(windows, %{key => provider}, 2, opts)

    assert_received {:provider_search, ["SIM-001", "SIM-002"]}
    refute_received {:provider_search, _}
  end

  defp search_capabilities do
    %{
      "contract_version" => "1.0",
      "operations" =>
        Map.new(
          ~w(opportunity_search contact_reservation contact_modification contact_cancellation inventory_discovery delivery_profile_provisioning),
          &{&1, true}
        ),
      "reservation" => %{
        "confirmation" => "immediate",
        "idempotency" => "native",
        "recovery" => "client_reference"
      },
      "events" => %{
        "polling" => true,
        "webhooks" => false,
        "delivery_semantics" => "at_least_once"
      },
      "search" => %{
        "spacecraft_batch_limit" => 2,
        "station_batch_limit" => 5,
        "page_size_limit" => 100
      },
      "delivery" => %{
        "kinds" => ["realtime_stream"],
        "protocols" => ["tcp"],
        "directions" => ["downlink"]
      }
    }
  end

  defp persist_spacecraft(organization_id, mission_id, suffix, name) do
    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: "spacecraft-#{suffix}-#{name}",
        mission_id: mission_id,
        display_name: "Spacecraft #{name}"
      })

    {:ok, spacecraft} = SpacecraftStore.persist_spacecraft(organization_id, spacecraft)
    spacecraft
  end

  defp persist_mapping(organization_id, mission_id, spacecraft, _suffix, source_ref) do
    endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: SourceEndpoints.managed_source_endpoint_id(spacecraft.spacecraft_id),
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        source_ref: source_ref,
        display_name: "#{spacecraft.display_name} provider identity"
      })

    {:ok, endpoint} = Cadence.SourceEndpointFixtures.persist(organization_id, endpoint)
    endpoint
  end

  defp persist_provider!(organization_id, mission_id, suffix) do
    now = ~U[2026-07-14 12:00:00.000000Z]

    provider =
      MissionProvider.new(%{
        provider_id: "provider-#{suffix}",
        mission_id: mission_id,
        display_name: "Ground Network Simulator",
        provider_type: :simulator,
        base_url: "http://simulator.test",
        credential_ref: "config://simulator",
        environment_ref: "run-alpha",
        last_validated_at: now,
        last_synced_at: now,
        metadata: %{"control_plane" => %{"status" => "healthy"}},
        inventory_sync_document: provider_inventory()
      })

    {:ok, provider} =
      ProviderSetup.persist_provider(organization_id, provider)

    provider
  end

  defp persist_provider_transport!(organization_id, mission_id, provider, suffix) do
    transport =
      Transport.new(%{
        transport_id: "transport-#{suffix}",
        mission_id: mission_id,
        display_name: "Simulator telemetry ingress",
        origin: :provider_managed,
        mission_provider_id: provider.provider_id,
        mission_provider_version: provider.version,
        service_profile_ref: %{"id" => "service-downlink", "version" => 3},
        delivery_profile_ref: %{"id" => "delivery-cadence", "version" => 7}
      })

    {:ok, transport} = Transports.persist_transport(organization_id, transport)
    transport
  end

  defp persist_rule!(organization_id, mission_id, spacecraft, transport, suffix) do
    rule =
      RoutingRule.new(%{
        routing_rule_id: "routing-rule-#{suffix}",
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        display_name: "Primary telemetry downlink",
        purpose_label: "Telemetry",
        direction: :inbound,
        transport_id: transport.transport_id,
        transport_version: transport.version,
        role: :primary
      })

    {:ok, rule} = RoutingRuleStore.create_routing_rule(organization_id, rule)
    rule
  end

  defp opportunity(route, starts_at) do
    %{
      "id" => "opportunity-alpha",
      "spacecraft_ref" => route.provider_spacecraft_ref,
      "ground_station_ref" => "station-alpha",
      "antenna_or_service_pool_ref" => "antenna-alpha",
      "service_profile_ref" => route.service_profile_ref["id"],
      "starts_at" => starts_at |> DateTime.add(300) |> DateTime.to_iso8601(),
      "ends_at" => starts_at |> DateTime.add(900) |> DateTime.to_iso8601(),
      "expires_at" => starts_at |> DateTime.add(60) |> DateTime.to_iso8601(),
      "availability" => "available",
      "synthetic" => true,
      "extensions" => %{}
    }
  end

  defp only_route(c) do
    assert {:ok, %{routes: [route], findings: []}} =
             ProviderScheduling.list_ready_downlink_routes(
               c.organization_id,
               c.mission_id,
               c.spacecraft.spacecraft_id
             )

    route
  end

  defp book(c, route) do
    id = Ids.new("opportunity")
    starts_at = DateTime.utc_now() |> DateTime.add(300) |> DateTime.truncate(:second)
    ends_at = DateTime.add(starts_at, 600)

    attrs =
      Map.merge(ProviderScheduling.route_evidence(route), %{
        "opportunity_ref" => id,
        "cadence_spacecraft_id" => route.spacecraft_id,
        "ground_station_ref" => "station-alpha",
        "antenna_or_service_pool_ref" => "station-alpha-antenna-1",
        "transport_display_name" => route.transport_display_name,
        "service_display_name" => route.service_display_name,
        "delivery_display_name" => route.delivery_display_name,
        "delivery_operator_summary" => route.delivery_operator_summary,
        "starts_at" => DateTime.to_iso8601(starts_at),
        "ends_at" => DateTime.to_iso8601(ends_at),
        "source_endpoint_refs" => [route.source_endpoint_id],
        "path_template_ids" => [route.path_template_id],
        "path_template_refs" => [
          %{
            "path_template_id" => route.path_template_id,
            "version" => route.path_template_version
          }
        ]
      })

    ProviderBooking.reserve(c.organization_id, c.mission_id, route.provider_id, attrs,
      client: FakeProviderClient,
      provider_contact_id: id,
      contact_window: %{starts_at: starts_at, ends_at: ends_at}
    )
  end

  defp provider_inventory do
    %{
      "service_profiles" => %{
        "items" => [
          %{
            "id" => "service-downlink",
            "version" => 3,
            "display_name" => "Realtime TT&C downlink",
            "direction" => "downlink",
            "state" => "active"
          }
        ]
      },
      "delivery_profiles" => %{
        "items" => [
          %{
            "id" => "delivery-cadence",
            "version" => 7,
            "display_name" => "Cadence primary ingress",
            "direction" => "downlink",
            "delivery_kind" => "realtime_stream",
            "supported_service_profile_refs" => ["service-downlink"],
            "state" => "ready",
            "operator_summary" => "Streaming to Cadence",
            "egress" => %{"source_addresses" => ["127.0.0.1/32", "::1/128"]},
            "target" => %{
              "protocol" => "tcp",
              "mode" => "provider_connects",
              "host" => "127.0.0.1",
              "port" => 5100
            },
            "framing" => %{
              "family" => "ccsds_tm",
              "mode" => "fixed_size",
              "frame_bytes" => 1115
            }
          }
        ]
      }
    }
  end
end
