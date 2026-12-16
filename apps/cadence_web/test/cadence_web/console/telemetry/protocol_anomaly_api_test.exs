defmodule CadenceWeb.Console.Telemetry.ProtocolAnomalyAPITest do
  @moduledoc """
  #1211: the per-mission protocol-anomaly reads, so relay refusals (and the frame anomalies) can
  be shown: a newest-first page, findings grouped by kind and cause at a fixed query count however
  many spacecraft, and the refusals open now. Rows go in the way the persistence path writes them.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.MissionRuntime.Protocol.Contracts.PacketRecord
  alias Cadence.MissionRuntime.Protocol.RecordArchive.Postgres.PacketRecordRow
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Storage.SampleRecords
  alias Cadence.TestSupport.PhysicalSampleFixtures
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    craft = TestFixtures.persist_spacecraft!(mission)

    %{user: user, org: org, mission: mission, craft: craft}
  end

  defp get_json(c, path, user \\ nil) do
    (user || c.user)
    |> TestFixtures.member_conn()
    |> get("/api/v1/missions/#{c.mission.mission_id}/protocol-anomalies" <> path)
  end

  defp anomaly!(c, attrs) do
    id = Map.get(attrs, :id, "anomaly-#{System.unique_integer([:positive])}")
    at = Map.get(attrs, :at, DateTime.utc_now())

    Repo.insert_all(
      "protocol_anomalies",
      [
        %{
          anomaly_id: id,
          organization_id: c.org.organization_id,
          mission_id: c.mission.mission_id,
          evidence_id: "evidence-#{id}",
          source_endpoint_ref: Map.get(attrs, :endpoint, "relay-endpoint"),
          spacecraft_id: Map.get(attrs, :craft, c.craft.spacecraft_id),
          protocol_family: "tm",
          direction: "downlink",
          anomaly_kind: Map.get(attrs, :kind, "relay_origin_unavailable"),
          scid: Map.get(attrs, :scid, 21),
          recorded_at: DateTime.to_naive(at),
          metadata:
            Map.get(attrs, :metadata, %{"cause" => "circuit_open", "reason" => "circuit_open"}),
          inserted_at: DateTime.to_naive(at)
        }
      ],
      prefix: "mission_runtime"
    )

    id
  end

  defp ago(seconds), do: DateTime.add(DateTime.utc_now(), -seconds, :second)

  describe "the list" do
    test "is newest first, paged by a cursor, with names beside the ids", c do
      for n <- 1..5, do: anomaly!(c, %{id: "a#{n}", at: ago(n * 60)})

      assert %{"data" => %{"anomalies" => [first, second]}, "meta" => %{"next_cursor" => cursor}} =
               c |> get_json("?limit=2") |> json_response(200)

      assert [first["id"], second["id"]] == ["a1", "a2"]
      assert first["kind"] == "relay_origin_unavailable"
      assert first["cause"] == "circuit_open"
      assert first["source_endpoint"]["id"] == "relay-endpoint"
      assert first["spacecraft"]["id"] == c.craft.spacecraft_id
      assert first["spacecraft"]["name"] == c.craft.display_name
      assert first["spacecraft"]["scid"] == c.craft.scid

      assert %{"data" => %{"anomalies" => rest}, "meta" => %{"next_cursor" => nil}} =
               c |> get_json("?limit=10&cursor=#{cursor}") |> json_response(200)

      assert Enum.map(rest, & &1["id"]) == ["a3", "a4", "a5"]
    end

    test "filters by kind, spacecraft, endpoint and window; an old anomaly is outside the default window",
         c do
      anomaly!(c, %{id: "relay", kind: "relay_origin_unavailable"})
      anomaly!(c, %{id: "frame", kind: "frame_decode_dropped", craft: nil, endpoint: "other"})
      anomaly!(c, %{id: "old", at: ago(3 * 86_400)})

      ids = fn query ->
        c
        |> get_json(query)
        |> json_response(200)
        |> get_in(["data", "anomalies"])
        |> Enum.map(& &1["id"])
      end

      assert Enum.sort(ids.("")) == ["frame", "relay"]
      assert ids.("?kind=frame_decode_dropped") == ["frame"]

      assert ids.("?kind=frame_decode_dropped,relay_origin_unavailable") |> Enum.sort() == [
               "frame",
               "relay"
             ]

      assert ids.("?source_endpoint_id=other") == ["frame"]
      assert ids.("?spacecraft_id=#{c.craft.spacecraft_id}") == ["relay"]
      from = DateTime.to_iso8601(ago(4 * 86_400))
      assert Enum.sort(ids.("?from=#{from}")) == ["frame", "old", "relay"]

      # No spacecraft is not a name made up.
      assert [%{"spacecraft" => nil}] =
               c
               |> get_json("?kind=frame_decode_dropped")
               |> json_response(200)
               |> get_in(["data", "anomalies"])
    end

    test "a relay refusal's detail is the allowlist, and nothing else leaks", c do
      anomaly!(c, %{
        id: "detail",
        metadata: %{
          "origin_endpoint_id" => "spacecraft_runtime:x",
          "packets" => 3,
          "attempts" => 4,
          "cause" => "partition_not_running",
          "reason" => ":partition_not_running",
          "internal_pid" => "#PID<0.1.0>"
        }
      })

      assert [%{"cause" => "partition_not_running", "detail" => detail}] =
               c |> get_json("") |> json_response(200) |> get_in(["data", "anomalies"])

      assert detail["packets"] == 3 and detail["attempts"] == 4
      refute Map.has_key?(detail, "internal_pid")
    end

    test "bad parameters are a 422 naming them", c do
      for {query, key} <- [
            {"?kind=nope", "kind"},
            {"?limit=0", "limit"},
            {"?limit=500", "limit"},
            {"?cursor=garbage", "cursor"},
            {"?from=yesterday", "from"}
          ] do
        assert %{"error" => %{"code" => "invalid_params", "details" => %{^key => _}}} =
                 c |> get_json(query) |> json_response(422)
      end
    end

    test "another organization's member reads nothing of this mission", c do
      anomaly!(c, %{id: "secret"})
      other_org = TestFixtures.persist_org!()
      other = TestFixtures.persist_user!()
      TestFixtures.grant_membership!(other, other_org)

      conn = get_json(c, "", other)
      assert conn.status in [403, 404]
      refute conn.resp_body =~ "secret"
    end
  end

  describe "the summary" do
    test "groups by kind and cause: 40 spacecraft with one cause are one finding", c do
      for n <- 1..40, do: anomaly!(c, %{craft: "craft-#{n}", scid: 100 + n})

      anomaly!(c, %{
        craft: "craft-1",
        metadata: %{"cause" => "partition_not_running", "reason" => ":partition_not_running"}
      })

      anomaly!(c, %{kind: "frame_decode_dropped", craft: nil, metadata: %{}})

      assert %{"data" => %{"groups" => groups}} = c |> get_json("/summary") |> json_response(200)

      circuit = Enum.find(groups, &(&1["cause"] == "circuit_open"))
      assert circuit["kind"] == "relay_origin_unavailable"
      assert circuit["anomalies"] == 40
      assert circuit["spacecraft_count"] == 40
      assert length(circuit["spacecraft"]) == 20
      assert circuit["source_endpoints"] == [%{"id" => "relay-endpoint", "label" => nil}]

      assert %{"anomalies" => 1, "spacecraft_count" => 1} =
               Enum.find(groups, &(&1["cause"] == "partition_not_running"))

      assert %{"anomalies" => 1, "spacecraft_count" => 0, "cause" => nil} =
               Enum.find(groups, &(&1["kind"] == "frame_decode_dropped"))

      assert length(groups) == 3
    end

    test "costs the same number of queries for 5 spacecraft as for 200", c do
      for n <- 1..5, do: anomaly!(c, %{craft: "few-#{n}"})
      # The first request warms what every request shares (the session, the scope).
      c |> get_json("/summary") |> json_response(200)
      few = queries(fn -> c |> get_json("/summary") |> json_response(200) end)

      for n <- 1..200, do: anomaly!(c, %{craft: "many-#{n}"})
      many = queries(fn -> c |> get_json("/summary") |> json_response(200) end)

      assert few == many
    end
  end

  describe "open refusals" do
    test "a craft refused recently and not heard since is open; heard again, it closes", c do
      craft = c.craft.spacecraft_id
      anomaly!(c, %{id: "r1", at: ago(120)})
      anomaly!(c, %{id: "r2", at: ago(60), metadata: %{"cause" => "partition_not_running"}})

      assert %{"data" => %{"refusals" => [open], "truncated" => false}} =
               c |> get_json("/open-refusals") |> json_response(200)

      assert open["spacecraft"]["id"] == craft
      assert open["relay"] == %{"id" => "relay-endpoint", "label" => nil}
      assert open["refusals"] == 2
      assert open["cause"] == "partition_not_running"

      # Its packets arrive again after the last refusal: closed.
      heard!(c, DateTime.add(ago(60), 30, :second))

      assert %{"data" => %{"refusals" => []}} =
               c |> get_json("/open-refusals") |> json_response(200)
    end

    test "a refusal older than the open window is not open, and a heard-before one still is", c do
      anomaly!(c, %{id: "stale", craft: "stale-craft", at: ago(3 * 3600)})
      anomaly!(c, %{id: "fresh", at: ago(30)})
      heard!(c, ago(600))

      assert %{"data" => %{"refusals" => [%{"spacecraft" => %{"id" => id}}]}} =
               c |> get_json("/open-refusals") |> json_response(200)

      assert id == c.craft.spacecraft_id
    end

    test "only relay_origin_unavailable counts", c do
      anomaly!(c, %{kind: "relay_origin_unroutable", at: ago(30)})
      anomaly!(c, %{kind: "frame_decode_dropped", at: ago(30)})

      assert %{"data" => %{"refusals" => []}} =
               c |> get_json("/open-refusals") |> json_response(200)
    end
  end

  # The newest receipt a craft has, as the durable history keeps it: a sample from a packet.
  defp heard!(c, at) do
    n = System.unique_integer([:positive])
    evidence_id = "heard-evidence-#{n}"
    packet_id = "heard-packet-#{n}"

    evidence =
      RawEvidence.new(%{
        evidence_id: evidence_id,
        mission_id: c.mission.mission_id,
        protocol_family: :tm,
        raw: <<1, 2>>,
        receipt_time: at
      })

    Repo.insert!(RawEvidenceRow.changeset(evidence))

    Repo.insert!(
      PacketRecordRow.changeset(%PacketRecord{
        packet_id: packet_id,
        evidence_id: evidence_id,
        mission_id: c.mission.mission_id,
        protocol_family: :tm,
        packet_kind: :space_packet,
        source_endpoint_ref: "relay-endpoint",
        apid: 42,
        sequence_flags: 3,
        sequence_count: 1,
        secondary_header?: false,
        packet_data: <<1, 2>>,
        receipt_time: at
      })
    )

    sample =
      PhysicalSampleFixtures.sample(%{
        sample_id: "heard-#{n}",
        mission_id: c.mission.mission_id,
        spacecraft_id: c.craft.spacecraft_id,
        packet_id: packet_id,
        evidence_id: evidence_id,
        receipt_time: at,
        generation_time: at,
        provenance: %{
          "storage" => %{
            "organization_id" => c.org.organization_id,
            "realm" => "flight",
            "data_source_id" => "source-physical",
            "binding_id" => "binding-physical",
            "source_endpoint_id" => "relay-endpoint"
          }
        }
      })

    SampleRecords.persist_samples([sample])
  end

  # How many statements a request runs.
  defp queries(fun) do
    parent = self()
    ref = make_ref()

    :telemetry.attach(
      {__MODULE__, ref},
      [:cadence, :repo, :query],
      fn _event, _measurements, _metadata, _config -> send(parent, {ref, :query}) end,
      nil
    )

    fun.()
    :telemetry.detach({__MODULE__, ref})
    count(ref, 0)
  end

  defp count(ref, n) do
    receive do
      {^ref, :query} -> count(ref, n + 1)
    after
      0 -> n
    end
  end
end
