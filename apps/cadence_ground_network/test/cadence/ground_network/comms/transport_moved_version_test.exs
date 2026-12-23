defmodule Cadence.GroundNetwork.Comms.TransportMovedVersionTest do
  @moduledoc """
  QA-MS3b03 (R148): a run reads its transports once, in `prepare_run/3`, and confirms them after
  its locks by version number. A transport whose version moved in between is read again and the
  run uses the new row; a run that still holds the old version (`previous`) when it reaches the
  check under its locks is refused, and the delivery-auth rule never decides from it.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Fleet.ChangeSets.Pipeline
  alias Cadence.GroundNetwork.Comms.ConfigKinds.Transport, as: Kind
  alias Cadence.GroundNetwork.Comms.TransportStore

  setup do
    %{organization_id: org, mission_id: mission} = configuration_mission("tmoved")
    port = 20_000 + rem(System.unique_integer([:positive]), 30_000)

    :ok = run!(org, mission, [create("t-a", port)])
    %{org: org, mission: mission}
  end

  test "a transport whose version moved after it was read is read again", ctx do
    stale = TransportStore.latest_transports(ctx.org, ctx.mission, ["t-a"])
    assert [%{version: 1}] = stale

    :ok = run!(ctx.org, ctx.mission, [rename("t-a", "Moved")])

    current = Kind.current_rows(ctx.org, ctx.mission, ["t-a"], stale)

    assert %{"t-a" => %{version: 2, display_name: "Moved"}} = current
  end

  test "a transport whose version did not move is kept as read", ctx do
    rows = TransportStore.latest_transports(ctx.org, ctx.mission, ["t-a"])

    assert Kind.current_rows(ctx.org, ctx.mission, ["t-a"], rows) ==
             %{"t-a" => hd(rows)}
  end

  test "a run holding the old version is refused and writes nothing", ctx do
    {_documents, context} = Kind.load_batch(ctx.org, ctx.mission, ["t-a"])
    assert %{"t-a" => %{version: 1} = old} = context.transports

    :ok = run!(ctx.org, ctx.mission, [rename("t-a", "Moved")])

    document = Kind.document(old)
    proposed = Map.put(document, "display_name", "Stale")

    transition = %{
      action: :update,
      id: "t-a",
      current: document,
      proposed: proposed,
      op: rename("t-a", "Stale")
    }

    assert {:ok, [outcome]} = Kind.write_batch(ctx.org, ctx.mission, [transition], context)
    assert outcome == Kind.store_refusal(:transport_changed)

    assert {:ok, %{version: 2, display_name: "Moved"}} =
             TransportStore.fetch_transport(ctx.org, ctx.mission, "t-a")
  end

  defp run!(org, mission, ops) do
    assert %{errors: [], conflicts: []} = Pipeline.run(org, mission, 1, ops)
    :ok
  end

  defp create(id, port) do
    op("create", id, %{
      "document" => %{
        "display_name" => "T",
        "origin" => "direct",
        "transport_kind" => "tcp_socket",
        "metadata" => %{},
        "configuration" => %{
          "mode" => "listen",
          "expected_peer_addresses" => ["127.0.0.1/32"],
          "direction_capability" => "inbound",
          "host" => "0.0.0.0",
          "port" => port,
          "framing_mode" => "raw",
          "tls_enabled" => "false"
        }
      }
    })
    |> Map.put(:entity_id, id)
  end

  defp rename(id, name),
    do: op("update", id, %{"changes" => [%{"path" => "display_name", "value" => name}]})

  defp op(action, id, payload) do
    %{
      op_id: "op-#{action}-#{id}-#{System.unique_integer([:positive])}",
      change_id: "change-#{id}",
      kind: "transport",
      entity_id: id,
      action: action,
      payload: payload,
      base: %{},
      touched_paths: []
    }
  end
end
