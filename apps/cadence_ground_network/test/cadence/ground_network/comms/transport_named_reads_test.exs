defmodule Cadence.GroundNetwork.Comms.TransportNamedReadsTest do
  @moduledoc """
  QA-MS3b03 (R139): what a preview of transport ops asks about the mission's other transports,
  it asks by name or by count: how many there are, which of those named are live, what they are
  called. The answers are the ones the whole list gave.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Fleet.ChangeSets.Pipeline
  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.Comms.ConfigKinds.Transport, as: Kind

  setup do
    %{organization_id: org, mission_id: mission} = configuration_mission("tnamed")
    %{organization_id: other_org, mission_id: other} = configuration_mission("tnamed-other")
    %{org: org, mission: mission, other_org: other_org, other: other}
  end

  test "the count is the live transports at their latest version", ctx do
    assert Comms.count_transports(ctx.org, ctx.mission) == 0

    run!(ctx, [
      create(1, "t-a", "Alpha"),
      create(2, "t-b", "Bravo"),
      create(3, "t-c", "Charlie")
    ])

    assert Comms.count_transports(ctx.org, ctx.mission) == 3

    run!(ctx, [rename(1, "t-a", "Alpha 2"), delete(2, "t-c")])

    assert Comms.count_transports(ctx.org, ctx.mission) == 2

    assert Comms.count_transports(ctx.org, ctx.mission) ==
             length(Comms.list_transports(ctx.org, ctx.mission))

    assert Comms.count_transports(ctx.other_org, ctx.other) == 0
  end

  test "transport_stations answers for the ids it is given, live ones only", ctx do
    run!(ctx, [create(1, "t-a", "Alpha"), create(2, "t-b", "Bravo"), create(3, "t-c", "Charlie")])
    run!(ctx, [rename(1, "t-a", "Alpha 2"), delete(2, "t-c")])

    found = Comms.transport_stations(ctx.org, ctx.mission, ["t-a", "t-c", "t-missing"])

    assert found == %{"t-a" => %{ground_station_id: nil}}
    assert Comms.transport_stations(ctx.org, ctx.mission, []) == %{}
    assert Comms.transport_stations(ctx.other_org, ctx.other, ["t-a"]) == %{}
  end

  test "names are the display names of the live transports, as the documents give them", ctx do
    run!(ctx, [create(1, "t-a", "Alpha"), create(2, "t-b", "Bravo"), create(3, "t-c", "Charlie")])
    run!(ctx, [rename(1, "t-a", "Alpha 2"), delete(2, "t-c")])

    ids = ["t-a", "t-b", "t-c", "t-missing"]
    names = Kind.names(ctx.org, ctx.mission, ids)

    assert names == %{"t-a" => "Alpha 2", "t-b" => "Bravo"}

    assert names ==
             ctx.org
             |> Kind.load(ctx.mission, ids)
             |> Map.new(fn {id, document} -> {id, document["display_name"]} end)

    assert Kind.names(ctx.org, ctx.mission, []) == %{}
  end

  defp run!(ctx, ops) do
    result = Pipeline.run(ctx.org, ctx.mission, 1, ops)
    assert result.errors == [], inspect(result.errors)
    assert result.conflicts == []
    result
  end

  defp create(i, id, name) do
    op(i, "create", id, %{
      "document" => %{
        "display_name" => name,
        "origin" => "direct",
        "transport_kind" => "tcp_socket",
        "metadata" => %{},
        "configuration" => %{
          "mode" => "listen",
          "expected_peer_addresses" => ["127.0.0.1/32"],
          "direction_capability" => "inbound",
          "host" => "0.0.0.0",
          "port" => 20_000 + rem(System.unique_integer([:positive]), 30_000),
          "framing_mode" => "raw"
        }
      }
    })
  end

  defp rename(i, id, name),
    do: op(i, "update", id, %{"changes" => [%{"path" => "display_name", "value" => name}]})

  defp delete(i, id), do: op(i, "delete", id, %{})

  defp op(i, action, id, payload) do
    %{
      op_id: "op-#{i}-#{id}-#{action}",
      change_id: "change-#{i}-#{id}-#{action}",
      kind: "transport",
      entity_id: id,
      action: action,
      payload: payload,
      base: %{},
      touched_paths: []
    }
  end
end
