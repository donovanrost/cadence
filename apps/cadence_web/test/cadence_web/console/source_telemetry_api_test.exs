defmodule CadenceWeb.Console.SourceTelemetryAPITest do
  @moduledoc """
  #698 slice 1: a transport's connection state as telemetry whose source is not a spacecraft: the
  latest and the interval history, scoped in SQL to the organization, mission and transport, with the
  writer's omissions said as `not_recorded` (transitions the writer did not record).
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Comms.{Transport, TransportStore}
  alias Cadence.OperationalEvents
  alias Cadence.OperationalEvents.Event
  alias Cadence.Repo
  alias CadenceWeb.TestFixtures

  @observable "comms.transport.connection_state"
  @base ~U[2026-11-20 12:00:00Z]
  @window "from=2026-11-20T00:00:00Z&to=2026-11-21T00:00:00Z"

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    transport!(org, mission, "tcp-a", "Earendil TCP A")
    transport!(org, mission, "tcp-b", "Earendil TCP B")
    %{user: user, org: org, mission: mission}
  end

  defp transport!(org, mission, id, name) do
    transport =
      Transport.new(%{
        mission_id: mission.mission_id,
        transport_id: id,
        display_name: name,
        transport_kind: :tcp_socket,
        direction_capability: :inbound,
        adapter_key: :tcp_socket,
        configuration: %{
          "mode" => "listen",
          "expected_peer_addresses" => ["127.0.0.1/32"],
          "direction_capability" => "inbound",
          "host" => "0.0.0.0",
          "port" => "#{20_000 + rem(System.unique_integer([:positive]), 40_000)}",
          "framing_mode" => "raw",
          "tls_enabled" => "false"
        }
      })

    {:ok, _} = TransportStore.persist_transport(org.organization_id, transport)
  end

  # One state change the writer would have recorded, `seconds` after the base time.
  defp state!(org, mission, transport, state, seconds, metadata \\ %{}, extra \\ %{}) do
    attrs =
      Map.merge(
        %{
          organization_id: org.organization_id,
          mission_id: mission.mission_id,
          observable_id: @observable,
          resource_id: transport,
          transport_id: transport,
          snapshot_id: "snap-#{System.unique_integer([:positive])}",
          connection_state: state,
          observed_at: DateTime.add(@base, seconds, :second),
          metadata: metadata
        },
        extra
      )

    {:ok, _event} =
      attrs
      |> Event.from_operational_observable_state_snapshot()
      |> OperationalEvents.persist_event()
  end

  defp get_json(c, path, query \\ @window, mission \\ nil) do
    mission = mission || c.mission

    c.user
    |> TestFixtures.member_conn()
    |> get("/api/v1/missions/#{mission.mission_id}/telemetry/sources#{path}?#{query}")
  end

  defp history(c, transport, query \\ @window, mission \\ nil),
    do: get_json(c, "/transport/#{transport}/points/#{@observable}/history", query, mission)

  test "the history is the state intervals, oldest first, the last one open", c do
    state!(c.org, c.mission, "tcp-a", :connecting, 0)
    state!(c.org, c.mission, "tcp-a", :connected, 10)
    state!(c.org, c.mission, "tcp-a", :disconnected, 70)

    assert %{"data" => data} = c |> history("tcp-a") |> json_response(200)
    assert data["kind"] == "transport" and data["id"] == "tcp-a"
    assert data["truncated"] == false
    assert data["samples"] == nil
    assert data["observable"]["observable_id"] == @observable

    assert [
             %{"state" => "connecting", "to" => to_connecting, "not_recorded" => 0},
             %{"state" => "connected", "not_recorded" => 0},
             %{"state" => "disconnected", "to" => nil}
           ] = data["intervals"]

    assert to_connecting == hd(tl(data["intervals"]))["from"]
    assert data["not_recorded_total"] == 0
  end

  test "omissions are said: not_recorded on the interval they fell in, and a window total",
       c do
    state!(c.org, c.mission, "tcp-a", :connected, 0)

    state!(c.org, c.mission, "tcp-a", :degraded, 30, %{
      "omitted" => %{"coalesced" => 3, "queue_full" => 2}
    })

    state!(c.org, c.mission, "tcp-a", :connected, 60, %{"omitted" => %{"write_failed" => 1}})
    state!(c.org, c.mission, "tcp-a", :disconnected, 90, %{"reason" => "provider_stopped"})

    data = c |> history("tcp-a") |> json_response(200) |> Map.fetch!("data")

    # The 5 lost before the change to degraded fell while it was connected, and the 1 lost before
    # the change back to connected fell while it was degraded.
    assert Enum.map(data["intervals"], &{&1["state"], &1["not_recorded"]}) == [
             {"connected", 5},
             {"degraded", 1},
             {"connected", 0},
             {"disconnected", 0}
           ]

    assert data["not_recorded_total"] == 6

    # The latest carries its own.
    [point] =
      c |> get_json("/transport/tcp-a/points") |> json_response(200) |> get_in(["data", "points"])

    assert point["observable_id"] == @observable
    assert point["latest"]["state"] == "disconnected"
    assert point["latest"]["not_recorded"] == 0
  end

  test "the state in force when the window opens is the first interval; its gap is not the window's",
       c do
    state!(c.org, c.mission, "tcp-a", :connected, -3_600, %{"omitted" => %{"coalesced" => 7}})
    state!(c.org, c.mission, "tcp-a", :degraded, 120)

    data =
      c
      |> history("tcp-a", "from=2026-11-20T11:59:00Z&to=2026-11-21T00:00:00Z")
      |> json_response(200)
      |> Map.fetch!("data")

    assert Enum.map(data["intervals"], & &1["state"]) == ["connected", "degraded"]
    # The 7 were lost before the opening state was recorded: not inside any interval shown.
    assert Enum.map(data["intervals"], & &1["not_recorded"]) == [0, 0]
    assert data["not_recorded_total"] == 0
  end

  test "a quiet transport reads in full behind a busy sibling", c do
    state!(c.org, c.mission, "tcp-a", :connected, 0)
    state!(c.org, c.mission, "tcp-a", :disconnected, 30)

    # More recent events of the sibling than any mission-wide batch would hold.
    Repo.query!(
      """
      INSERT INTO operational_events (event_id, organization_id, mission_id, occurred_at, recorded_at,
                                      category, kind, severity, subject_kind, subject_id, payload_document,
                                      source_record_kind, source_record_id, inserted_at)
      SELECT 'busy-' || g, $1, $2, TIMESTAMP '2026-11-20 13:00:00' + (g || ' seconds')::interval,
             TIMESTAMP '2026-11-20 13:00:00' + (g || ' seconds')::interval,
             'operational_observable', 'operational_observable_state_changed', 'info', 'transport', 'tcp-b',
             jsonb_build_object('value', jsonb_build_object('observable_id', $3::text, 'connection_state',
                                (ARRAY['connected', 'degraded'])[1 + g % 2])),
             'connection_state_snapshot', 'busy-snap-' || g,
             TIMESTAMP '2026-11-20 13:00:00' + (g || ' seconds')::interval
      FROM generate_series(1, 1500) g
      """,
      [c.org.organization_id, c.mission.mission_id, @observable]
    )

    data = c |> history("tcp-a") |> json_response(200) |> Map.fetch!("data")
    assert Enum.map(data["intervals"], & &1["state"]) == ["connected", "disconnected"]

    busy =
      c |> history("tcp-b", @window <> "&limit=10") |> json_response(200) |> Map.fetch!("data")

    assert busy["truncated"] == true
    assert length(busy["intervals"]) <= 11
  end

  test "limit keeps the newest changes and says it truncated", c do
    for {state, at} <- [connecting: 0, connected: 10, degraded: 20, connected: 30] do
      state!(c.org, c.mission, "tcp-a", state, at)
    end

    data =
      c |> history("tcp-a", @window <> "&limit=2") |> json_response(200) |> Map.fetch!("data")

    assert data["truncated"] == true
    assert Enum.map(data["intervals"], & &1["state"]) == ["degraded", "connected"]
  end

  test "events of a replay run are not the live transport's", c do
    state!(c.org, c.mission, "tcp-a", :connected, 0)
    state!(c.org, c.mission, "tcp-a", :disconnected, 30, %{}, %{replay_run_id: "replay-run-1"})

    data = c |> history("tcp-a") |> json_response(200) |> Map.fetch!("data")
    assert Enum.map(data["intervals"], & &1["state"]) == ["connected"]
  end

  test "the sources list names the transport with its observable count", c do
    state!(c.org, c.mission, "tcp-a", :connected, 0)

    assert %{"data" => %{"sources" => [source]}} = c |> get_json("") |> json_response(200)
    assert %{"kind" => "transport", "id" => "tcp-a", "name" => "Earendil TCP A"} = source
    assert source["observable_count"] == 1
  end

  test "another mission's or organization's transport, and an unknown one, are not found", c do
    other_org = TestFixtures.persist_org!()
    other_mission = TestFixtures.persist_mission!(other_org)
    transport!(other_org, other_mission, "tcp-other", "Other")
    state!(other_org, other_mission, "tcp-other", :connected, 0)
    own_mission = TestFixtures.persist_mission!(c.org)

    # The id of another organization's transport, under this mission.
    assert c |> history("tcp-other") |> json_response(404)
    assert c |> get_json("/transport/tcp-other/points") |> json_response(404)
    # Known in one mission of the organization, asked under another.
    state!(c.org, c.mission, "tcp-a", :connected, 0)
    assert c |> history("tcp-a", @window, own_mission) |> json_response(404)
    assert c |> history("tcp-nope") |> json_response(404)
    # Another organization's mission isn't the member's.
    assert c |> history("tcp-other", @window, other_mission) |> json_response(404)
  end

  test "an unknown observable and a source kind with no producer are refused", c do
    state!(c.org, c.mission, "tcp-a", :connected, 0)

    assert c
           |> get_json("/transport/tcp-a/points/not.an.observable/history")
           |> json_response(404)

    assert c |> get_json("/ground_station/gs-1/points") |> json_response(422)
    assert c |> history("tcp-a", "from=garbage") |> json_response(422)
    assert c |> history("tcp-a", @window <> "&limit=0") |> json_response(422)
  end
end
