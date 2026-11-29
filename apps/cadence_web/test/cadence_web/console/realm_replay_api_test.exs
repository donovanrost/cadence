defmodule CadenceWeb.Console.RealmReplayAPITest do
  @moduledoc """
  #697: the Telemetry sample reads (history, raw observations, the points' latest) take a realm and,
  for a replay, a run; each realm reads only its own data; the source is named in every answer so a
  replay can't read as live flight; a run of another mission or organization is not found.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Control.Replay.Store.{ReplayRunRow, ReplayTelemetrySampleRow}
  alias Cadence.Ingress.RawEvidence
  alias Cadence.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.Protocol.PacketRecord
  alias Cadence.Protocol.RecordArchive.Postgres.PacketRecordRow
  alias Cadence.Reads.PointHistory
  alias Cadence.Replay.Run
  alias Cadence.Repo
  alias Cadence.Telemetry.{Sample, SampleRecords}
  alias Cadence.TestSupport.PhysicalSampleFixtures
  alias CadenceWeb.TestFixtures

  @point "HK.counter"
  @base ~U[2026-11-20 12:00:00Z]

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    craft = TestFixtures.persist_spacecraft!(mission)
    c = %{user: user, org: org, mission: mission, craft: craft}

    {evidence_id, packet_id} = evidence!(mission, "own")
    Map.merge(c, %{evidence_id: evidence_id, packet_id: packet_id})
  end

  defp evidence!(mission, tag) do
    evidence_id = "ev-#{tag}-#{System.unique_integer([:positive])}"
    packet_id = "pk-#{tag}-#{System.unique_integer([:positive])}"

    Repo.insert!(
      RawEvidenceRow.changeset(
        RawEvidence.new(%{
          evidence_id: evidence_id,
          mission_id: mission.mission_id,
          protocol_family: :tm,
          raw: <<1, 2>>,
          receipt_time: @base
        })
      )
    )

    Repo.insert!(
      PacketRecordRow.changeset(%PacketRecord{
        packet_id: packet_id,
        evidence_id: evidence_id,
        mission_id: mission.mission_id,
        protocol_family: :tm,
        packet_kind: :space_packet,
        source_endpoint_ref: "ep",
        apid: 42,
        sequence_flags: 3,
        sequence_count: 1,
        secondary_header?: false,
        packet_data: <<1, 2>>,
        receipt_time: @base
      })
    )

    {evidence_id, packet_id}
  end

  # The read model's storage provenance carries the realm.
  defp sample!(c, id, value, at, realm) do
    {:ok, _} =
      {:ok,
       SampleRecords.persist_samples([
         PhysicalSampleFixtures.sample(%{
           sample_id: id,
           mission_id: c.mission.mission_id,
           spacecraft_id: c.craft.spacecraft_id,
           point_id: @point,
           packet_id: c.packet_id,
           evidence_id: c.evidence_id,
           engineering_value: value,
           raw_value: value,
           receipt_time: DateTime.add(@base, at, :second),
           generation_time: DateTime.add(@base, at, :second),
           provenance: %{
             "storage" => %{
               "organization_id" => c.org.organization_id,
               "realm" => realm,
               "data_source_id" => "managed_questdb_primary",
               "binding_id" => "default_flight_telemetry",
               "source_endpoint_id" => "ep",
               "validity_state" => "canonical",
               "observation_identity_id" => "ident-#{id}"
             }
           }
         })
       ])}
  end

  defp run!(mission, attrs \\ %{}) do
    run =
      Run.new(
        Map.merge(
          %{
            mission_id: mission.mission_id,
            binding_set_id: "bs-1",
            binding_set_version: 1,
            status: :completed,
            replayed_sample_count: 3,
            completed_at: @base,
            metadata: %{"scope" => %{"label" => "Pass 14 re-run"}}
          },
          attrs
        )
      )

    Repo.insert!(ReplayRunRow.changeset(run))
    run
  end

  defp replay_sample!(c, run, id, value, at) do
    sample = %Sample{
      sample_id: id,
      mission_id: c.mission.mission_id,
      spacecraft_id: c.craft.spacecraft_id,
      point_id: @point,
      point_name: "counter",
      packet_definition_id: "def-1",
      packet_definition_version: 1,
      packet_id: c.packet_id,
      evidence_id: c.evidence_id,
      raw_value: value,
      engineering_value: value,
      quality_state: :good,
      generation_time: DateTime.add(@base, at, :second),
      receipt_time: DateTime.add(@base, at, :second),
      provenance: %{}
    }

    Repo.insert!(ReplayTelemetrySampleRow.changeset(run.replay_run_id, sample))
  end

  defp get_json(c, path, query, user \\ nil) do
    (user || c.user)
    |> TestFixtures.member_conn()
    |> get("/api/v1/missions/#{c.mission.mission_id}#{path}?#{query}")
  end

  @window "from=2026-11-20T11:00:00Z&to=2026-11-20T13:00:00Z"

  describe "the raw observations by realm" do
    setup c do
      sample!(c, "flight-1", 10, 10, "flight")
      sample!(c, "flight-2", 11, 20, "flight")
      sample!(c, "sim-1", 99, 15, "simulation")
      run = run!(c.mission)
      replay_sample!(c, run, "replay-1", 500, 12)
      replay_sample!(c, run, "replay-2", 501, 22)
      %{run: run}
    end

    defp ids(conn),
      do:
        conn
        |> json_response(200)
        |> get_in(["data", "observations"])
        |> Enum.map(& &1["sample_id"])

    test "flight is the default and reads only flight", c do
      conn = get_json(c, "/telemetry/points/#{@point}/observations", @window)
      assert ids(conn) == ["flight-2", "flight-1"]

      assert %{"realm" => "flight", "live" => true, "replay_run" => nil} =
               json_response(conn, 200)["data"]["source"]
    end

    test "simulation reads its own rows and says it is not live", c do
      conn =
        get_json(c, "/telemetry/points/#{@point}/observations", @window <> "&realm=simulation")

      assert ids(conn) == ["sim-1"]

      assert %{"realm" => "simulation", "live" => false} =
               json_response(conn, 200)["data"]["source"]
    end

    test "a replay reads the run's outputs, names the run, and never reads as live", c do
      conn =
        get_json(
          c,
          "/telemetry/points/#{@point}/observations",
          @window <> "&realm=replay&replay_run_id=#{c.run.replay_run_id}"
        )

      assert ids(conn) == ["replay-2", "replay-1"]
      data = json_response(conn, 200)["data"]

      assert %{
               "realm" => "replay",
               "live" => false,
               "replay_run" => %{
                 "id" => id,
                 "label" => "Pass 14 re-run",
                 "status" => "completed",
                 "sample_count" => 3
               }
             } = data["source"]

      assert id == c.run.replay_run_id

      [row | _] = data["observations"]

      assert row["validity"] == "canonical" and row["effective"] == "canonical" and
               row["revision"] == nil

      assert row["spacecraft"]["name"] == c.craft.display_name
    end

    test "a replay pages by keyset too", c do
      query = @window <> "&realm=replay&replay_run_id=#{c.run.replay_run_id}&limit=1"
      first = get_json(c, "/telemetry/points/#{@point}/observations", query) |> json_response(200)
      assert [%{"sample_id" => "replay-2"}] = first["data"]["observations"]

      next =
        get_json(
          c,
          "/telemetry/points/#{@point}/observations",
          query <> "&cursor=#{first["meta"]["next_cursor"]}"
        )
        |> json_response(200)

      assert [%{"sample_id" => "replay-1"}] = next["data"]["observations"]
      assert next["meta"]["next_cursor"] == nil
    end
  end

  describe "the history by realm" do
    test "a replay's buckets come from the run, flight's from flight", c do
      sample!(c, "flight-1", 10, 10, "flight")
      run = run!(c.mission)
      replay_sample!(c, run, "replay-1", 500, 12)

      flight =
        get_json(c, "/telemetry/points/#{@point}/history", "#{@window}&max_points=10")
        |> json_response(200)

      assert [%{"mean" => 10.0}] = flight["data"]["buckets"]
      assert flight["data"]["source"]["live"] == true

      replayed =
        get_json(
          c,
          "/telemetry/points/#{@point}/history",
          "#{@window}&max_points=10&realm=replay&replay_run_id=#{run.replay_run_id}"
        )
        |> json_response(200)

      assert [%{"mean" => 500.0}] = replayed["data"]["buckets"]
      assert replayed["data"]["source"]["realm"] == "replay"
      assert replayed["data"]["source"]["replay_run"]["id"] == run.replay_run_id
    end

    test "a capped replay window keeps the run's newest samples", c do
      run = run!(c.mission)
      for n <- 0..7, do: replay_sample!(c, run, "replay-cap-#{n}", n * 1.0, n)

      {:ok, history} =
        PointHistory.load(c.org.organization_id, c.mission.mission_id, @point, %{
          from: ~U[2026-11-20 00:00:00Z],
          to: ~U[2026-11-21 00:00:00Z],
          max_points: 500,
          realm: :replay,
          replay_run_id: run.replay_run_id,
          spacecraft_id: c.craft.spacecraft_id,
          time_axis: :receipt_time,
          raw_sample_limit: 3
        })

      assert history.truncated == true
      assert history.buckets |> Enum.map(& &1.count) |> Enum.sum() == 3
      assert history.buckets |> Enum.map(& &1.min) |> Enum.min() == 5.0
      assert history.buckets |> Enum.map(& &1.max) |> Enum.max() == 7.0
    end
  end

  describe "the points' latest by realm" do
    test "flight reads the live/durable value, a replay the run's, a simulation its own", c do
      CadenceWeb.MissionReadModelFixtures.seed_mission_read_models(
        c.org.organization_id,
        c.mission.mission_id
      )

      {:ok, _activation} =
        Cadence.Activations.record_binding_set_activation(
          c.org.organization_id,
          c.mission.mission_id,
          "read-models",
          1,
          binding_set_content_sha256: String.duplicate("0", 64)
        )

      sample!(c, "flight-1", 10, 10, "flight")
      sample!(c, "sim-1", 99, 15, "simulation")
      run = run!(c.mission)
      replay_sample!(c, run, "replay-1", 500, 12)
      base = "q=counter&spacecraft_id=#{c.craft.spacecraft_id}"

      latest = fn query ->
        conn = get_json(c, "/telemetry/points", query)
        data = json_response(conn, 200)["data"]

        {data["source"],
         data["points"] |> Enum.find(&(&1["id"] == @point)) |> then(&(&1 && &1["latest"]))}
      end

      {source, replay_latest} = latest.("#{base}&realm=replay&replay_run_id=#{run.replay_run_id}")
      assert source["realm"] == "replay" and source["live"] == false
      assert %{"value" => 500, "source" => "replay", "limit_state" => "no_data"} = replay_latest

      {source, flight_latest} = latest.(base)
      assert source["live"] == true
      refute flight_latest && flight_latest["source"] == "replay"
    end
  end

  describe "the parameters and the tenant scope" do
    test "a replay without its run, or a run for another realm, is a 422", c do
      assert %{"error" => %{"details" => %{"replay_run_id" => _}}} =
               c
               |> get_json("/telemetry/points/#{@point}/observations", @window <> "&realm=replay")
               |> json_response(422)

      assert %{"error" => %{"details" => %{"replay_run_id" => _}}} =
               c
               |> get_json(
                 "/telemetry/points/#{@point}/history",
                 @window <> "&replay_run_id=run-x"
               )
               |> json_response(422)

      assert %{"error" => %{"details" => %{"realm" => _}}} =
               c
               |> get_json("/telemetry/points/#{@point}/observations", @window <> "&realm=nope")
               |> json_response(422)
    end

    test "a run of another mission or organization is not found, and never described", c do
      other_mission = TestFixtures.persist_mission!(c.org)
      same_org_other_mission = run!(other_mission)

      other_org = TestFixtures.persist_org!()
      foreign_mission = TestFixtures.persist_mission!(other_org)
      foreign = run!(foreign_mission, %{metadata: %{"scope" => %{"label" => "SECRET LABEL"}}})

      for run <- [same_org_other_mission, foreign], path <- ["observations", "history"] do
        conn =
          get_json(
            c,
            "/telemetry/points/#{@point}/#{path}",
            @window <> "&realm=replay&replay_run_id=#{run.replay_run_id}"
          )

        assert %{"error" => %{"code" => "replay_run_not_found"}} = json_response(conn, 404)
        refute conn.resp_body =~ "SECRET LABEL"
      end
    end
  end

  describe "the replay runs list" do
    test "lists this mission's runs newest first, scoped", c do
      older = run!(c.mission, %{started_at: ~U[2026-11-19 10:00:00Z], metadata: %{}})
      newer = run!(c.mission, %{started_at: ~U[2026-11-20 10:00:00Z]})
      run!(TestFixtures.persist_mission!(c.org))

      assert %{"data" => %{"runs" => [first, second]}} =
               c |> get_json("/replay-runs", "") |> json_response(200)

      assert first["id"] == newer.replay_run_id and second["id"] == older.replay_run_id
      assert first["label"] == "Pass 14 re-run" and second["label"] == nil

      assert %{
               "status" => "completed",
               "sample_count" => 3,
               "binding_set_version" => 1,
               "failure" => nil
             } = first

      assert [_one] =
               c
               |> get_json("/replay-runs", "limit=1")
               |> json_response(200)
               |> get_in(["data", "runs"])

      assert %{"error" => %{"details" => %{"limit" => _}}} =
               c |> get_json("/replay-runs", "limit=500") |> json_response(422)
    end

    test "another organization's member sees none of them", c do
      run!(c.mission)
      other_org = TestFixtures.persist_org!()
      other = TestFixtures.persist_user!()
      TestFixtures.grant_membership!(other, other_org)

      conn = get_json(c, "/replay-runs", "", other)
      assert conn.status in [403, 404]
    end
  end
end
