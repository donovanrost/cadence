defmodule Cadence.Reads.SpacecraftDetailTest do
  use ExUnit.Case, async: true

  alias Cadence.Management.Comms.Contracts.{RoutingRule, Transport}
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.Management.Spacecraft
  alias Cadence.Management.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Reads.SpacecraftDetail

  @profile %SpacecraftType{spacecraft_type_id: "p", display_name: "Block 1", version: 4}

  defp craft(opts) do
    %Spacecraft{
      spacecraft_id: "sc",
      display_name: "SC",
      scid: Keyword.get(opts, :scid, 7),
      spacecraft_type_id: Keyword.get(opts, :profile_id, "p"),
      spacecraft_type_version: Keyword.get(opts, :version, 4),
      metadata: %{"plane" => 3}
    }
  end

  defp checks(detail), do: Map.new(detail.readiness.checks, &{&1.key, &1.status})

  test "ready spacecraft with a pinned latest profile and a usable rule" do
    detail =
      SpacecraftDetail.build(%{
        spacecraft: craft([]),
        profiles: [@profile],
        routing_rules: [
          %RoutingRule{
            routing_rule_id: "r1",
            spacecraft_id: "sc",
            display_name: "Primary downlink",
            direction: :inbound,
            role: :primary,
            transport_id: "t1",
            lifecycle_state: :active,
            enabled?: true
          }
        ],
        transports: [%Transport{transport_id: "t1", display_name: "Svalbard X"}],
        last_received_at: ~U[2026-11-08 02:00:00Z]
      })

    assert detail.readiness.ready

    assert checks(detail) == %{
             identity: :ready,
             profile: :ready,
             routing: :ready,
             telemetry: :ready
           }

    assert detail.profile == %{id: "p", name: "Block 1", version: 4, latest_version: 4}

    assert [%{transport: %{name: "Svalbard X"} = transport, active: true, enabled: true}] =
             detail.routing_rules

    # A route doesn't pin a transport version (routing drop (a)).
    refute Map.has_key?(transport, :version)

    assert detail.spacecraft.plane == 3
  end

  test "older pinned version is a caution; missing SCID and rules are blockers" do
    detail =
      SpacecraftDetail.build(%{spacecraft: craft(scid: nil, version: 2), profiles: [@profile]})

    refute detail.readiness.ready

    assert checks(detail) == %{
             identity: :blocker,
             profile: :caution,
             routing: :blocker,
             telemetry: :not_set_up
           }
  end

  test "a caution alone (an older profile version) is still ready (qa, L17)" do
    rule = %RoutingRule{
      routing_rule_id: "r1",
      spacecraft_id: "sc",
      direction: :inbound,
      role: :primary,
      transport_id: "t1",
      lifecycle_state: :active,
      enabled?: true
    }

    detail =
      SpacecraftDetail.build(%{
        spacecraft: craft(version: 1),
        profiles: [@profile],
        routing_rules: [rule],
        transports: []
      })

    assert checks(detail).profile == :caution
    assert detail.readiness.ready
  end

  # #1201: the spacecraft page edits the provider's name for the spacecraft on its managed
  # source endpoint, the one its routes deliver to.
  test "the managed source endpoint and its provider reference" do
    sc = craft([])
    managed = SourceEndpoints.managed_source_endpoint_id(sc.spacecraft_id)

    endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: managed,
        mission_id: "m",
        spacecraft_id: sc.spacecraft_id,
        source_ref: "EARENDIL-001"
      })

    assert %{managed_source_endpoint: %{id: ^managed, exists: true, source_ref: "EARENDIL-001"}} =
             SpacecraftDetail.build(%{spacecraft: sc, managed_endpoint: endpoint})

    assert %{managed_source_endpoint: %{id: ^managed, exists: false, source_ref: nil}} =
             SpacecraftDetail.build(%{spacecraft: sc})
  end

  test "a deleted pinned profile is a blocker" do
    detail = SpacecraftDetail.build(%{spacecraft: craft([]), profiles: []})
    assert checks(detail).profile == :blocker
    assert detail.profile == %{id: "p", name: nil, version: 4, latest_version: nil}
  end
end
