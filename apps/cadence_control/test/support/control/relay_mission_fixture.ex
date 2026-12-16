defmodule Cadence.RelayMissionFixture do
  @moduledoc """
  A mission for relay tests (#1078 P5 slice E1b): relay craft R (SCID 11) and a second relay R2
  (SCID 12), each on its managed endpoint (where its downlink lands, #1191) declaring origin craft
  A (SCID 21, also on its managed endpoint, a catalog limit on HEALTH.mode / HEALTH.aux). All three
  are activated through the configuration lane. Returns the context map the relay tests use.
  """
  import ExUnit.Assertions

  alias Cadence.CompositionFixtures
  alias Cadence.Control.ActivationExecution, as: ControlActivations
  alias Cadence.Control.Configuration
  alias Cadence.Control.Missions.MissionRuntime, as: ControlMissionRuntime
  alias Cadence.Control.SpacecraftConfiguration.Review
  alias Cadence.Management.ActivationPolicy
  alias Cadence.Management.Activations
  alias Cadence.Management.Applications.TelemetryDecomFixtures, as: Fixtures
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft.Contracts.ConfigurationInput
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Management.SpacecraftDrafts
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.MissionCoordinator
  alias Cadence.Platform.Missions

  @limited_yaml """
  packets:
    - name: HEALTH
      apid: 42
      items:
        - name: mode
          data_type: uint
          bit_offset: 0
          bit_size: 8
          limits:
            yellow_high: 5
            red_high: 20
        - name: aux
          data_type: uint
          bit_offset: 8
          bit_size: 8
          limits:
            yellow_high: 5
            red_high: 20
  commands: []
  """

  @frame_size 10
  @relay2_scid 12
  @frame_size 10
  @relay_scid 11
  @origin_scid 21

  @relay_scid 11
  @relay2_scid 12
  @origin_scid 21

  @doc "The mission, fully activated and running. Stops it when the test exits."
  def setup!(opts \\ []) do
    frame_size = Keyword.get(opts, :frame_size, @frame_size)

    org = "org-relay-e2e-#{System.unique_integer([:positive])}"
    mid = "mission-relay-e2e-#{System.unique_integer([:positive])}"

    # A, the origin craft: its telemetry is bound to its managed source endpoint.
    {origin, revision, _primary} = Fixtures.setup_imported_mission!(org, mid)
    {:ok, origin} = SpacecraftStore.update_spacecraft(org, %{origin | scid: @origin_scid})
    {:ok, managed} = SourceEndpoints.ensure_managed_source_endpoint(org, origin)

    # R, the relay craft, on its managed endpoint, declaring A.
    relay_craft = Fixtures.persist_spacecraft!(org, mid, display_name: "Relay")

    {:ok, relay_craft} =
      SpacecraftStore.update_spacecraft(org, %{relay_craft | scid: @relay_scid})

    # Its downlink lands on its managed endpoint, which declares the relay (#1191).
    {:ok, relay_endpoint} = SourceEndpoints.ensure_managed_source_endpoint(org, relay_craft)

    {:ok, relay_endpoint} =
      SourceEndpoints.write_relay(org, mid, relay_endpoint.source_endpoint_id, %{
        "origin_spacecraft_ids" => [origin.spacecraft_id]
      })

    # A second relay that also carries A (a craft can be reached through more than one).
    relay2_craft = Fixtures.persist_spacecraft!(org, mid, display_name: "Relay 2")

    {:ok, relay2_craft} =
      SpacecraftStore.update_spacecraft(org, %{relay2_craft | scid: @relay2_scid})

    # Its downlink lands on its managed endpoint, which declares the relay (#1191).
    {:ok, relay2_endpoint} = SourceEndpoints.ensure_managed_source_endpoint(org, relay2_craft)

    {:ok, relay2_endpoint} =
      SourceEndpoints.write_relay(org, mid, relay2_endpoint.source_endpoint_id, %{
        "origin_spacecraft_ids" => [origin.spacecraft_id]
      })

    {:ok, mission} = Missions.fetch_mission(org, mid)
    scope = Fixtures.user_scope(org, "operator")
    policy = ActivationPolicy.load(org, mid)

    {:ok, _} =
      ActivationPolicy.save(scope, mid, policy.token, %{
        "value" => %{"approval_requirement" => "direct"}
      })

    c = %{
      frame_size: frame_size,
      org: org,
      mission: mission,
      scope: scope,
      origin: origin,
      origin_endpoint: managed,
      relay: relay_craft,
      endpoint: relay_endpoint,
      relay2: relay2_craft,
      endpoint2: relay2_endpoint
    }

    configure(c, revision.catalog_revision_id)

    limited =
      Fixtures.persist_imported_revision!(org, mid, revision_label: "Limits", yaml: @limited_yaml)

    profile = profile!(c, revision.catalog_revision_id)

    apply!(c, [
      update(
        "spacecraft_profile",
        profile,
        "composition_id",
        pin!(c, limited.catalog_revision_id)
      )
    ])

    readmit!(c)

    ExUnit.Callbacks.on_exit(fn -> Engine.stop_mission(mid) end)
    Map.put(c, :profile, profile)
  end

  @doc """
  Another generation: imports a catalog revision from `yaml` (limits on HEALTH.mode / HEALTH.aux, as
  `@limited_yaml`), pins the profile to it and applies the change, so the fleet's revision changes
  and the generation's receipt is recorded. Returns the new revision's id.
  """
  def change_limits!(c, label, yaml) do
    revision =
      Fixtures.persist_imported_revision!(c.org, c.mission.mission_id,
        revision_label: label,
        yaml: yaml
      )

    apply!(c, [
      update(
        "spacecraft_profile",
        c.profile,
        "composition_id",
        pin!(c, revision.catalog_revision_id)
      )
    ])

    readmit!(c)
    revision.catalog_revision_id
  end

  @doc "The limits yaml of the fixture's first generation, with the given HEALTH.mode thresholds."
  def limits_yaml(yellow_high, red_high) do
    @limited_yaml
    |> String.replace("yellow_high: 5", "yellow_high: #{yellow_high}")
    |> String.replace("red_high: 20", "red_high: #{red_high}")
  end

  @doc "The yaml of a catalog with no limits."
  def unlimited_yaml do
    String.replace(@limited_yaml, ~r/\n\s+limits:\n\s+yellow_high: \d+\n\s+red_high: \d+/, "")
  end

  def readmit!(c) do
    reconciler = ControlMissionRuntime.reconciler_name(c.mission.mission_id)
    old = GenServer.whereis(reconciler)
    Process.exit(old, :kill)

    assert_eventually(fn ->
      pid = GenServer.whereis(reconciler)

      pid not in [nil, old] and
        match?(
          %{applied_generation: g, last_error: nil} when is_integer(g),
          GenServer.call(pid, :snapshot)
        )
    end)

    {:ok, spec} = MissionCoordinator.active_spec(c.mission.mission_id)
    spec
  end

  def assert_eventually(fun, attempts \\ 100)
  def assert_eventually(_fun, 0), do: flunk("condition was not satisfied in time")

  def assert_eventually(fun, attempts) do
    if fun.() do
      :ok
    else
      Process.sleep(50)
      assert_eventually(fun, attempts - 1)
    end
  end

  # Both crafts take the profile (D3, #544: it pins its catalog's composition).
  defp profile!(c, catalog) do
    id = "profile-relay-e2e-#{System.unique_integer([:positive])}"

    apply!(c, [
      %{
        kind: "spacecraft_profile",
        action: :create,
        entity_id: id,
        document: %{
          "display_name" => "Relay e2e profile",
          "downlink_protocol" => "tm",
          "uplink_protocol" => "tc",
          "composition_id" => pin!(c, catalog),
          "frame_parameters" => %{"frame_size" => c.frame_size, "ocf_length" => 0}
        }
      }
    ])

    for craft <- [c.origin, c.relay, c.relay2] do
      apply!(c, [
        %{
          kind: "spacecraft",
          action: :update,
          entity_id: craft.spacecraft_id,
          changes: [
            %{path: "spacecraft_type_id", value: id},
            %{path: "spacecraft_type_version", value: 1}
          ]
        }
      ])
    end

    id
  end

  defp pin!(c, catalog), do: CompositionFixtures.pin!(c.org, c.mission.mission_id, catalog)

  defp update(kind, id, path, value),
    do: %{kind: kind, action: :update, entity_id: id, changes: [%{path: path, value: value}]}

  defp apply!(c, ops) do
    {:ok, staged} = Configuration.stage(c.scope, c.mission.mission_id, %{summary: "E2E"}, ops)

    {:ok, %{state: :applied}} =
      Configuration.submit(c.scope, c.mission.mission_id, staged.change_set_id, %{
        reason: "Relay hand-off end-to-end test",
        expected_version: staged.version,
        acknowledged_holds: true
      })
  end

  # Both crafts' telemetry on, one approved activation for the pair.
  defp configure(c, catalog) do
    crafts = [c.origin, c.relay, c.relay2]

    for craft <- crafts do
      :ok =
        Fixtures.change_set_switches!(c.org, c.mission.mission_id, craft.spacecraft_id, %{
          "telemetry_enabled" => true,
          "commanding_enabled" => true
        })
    end

    document =
      Map.merge(ConfigurationInput.empty(), %{
        "catalog_revision_id" => catalog,
        "handled_apids" => [42]
      })

    tokens =
      for craft <- crafts, into: %{} do
        current = SpacecraftDrafts.snapshot(c.mission, craft)

        {:ok, _} =
          SpacecraftDrafts.save(
            c.scope,
            c.mission.mission_id,
            craft.spacecraft_id,
            current.token,
            document
          )

        {craft.spacecraft_id, SpacecraftDrafts.snapshot(c.mission, craft).token}
      end

    {:ok, request} = Review.request_many(c.scope, c.mission.mission_id, tokens)
    {:ok, approved} = Activations.fetch_approved(request.activation_request_id)
    {:ok, %{status: :succeeded}} = ControlActivations.execute(approved)
  end
end
