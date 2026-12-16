defmodule CadenceWeb.Console.Telemetry.ObservationAPITest do
  @moduledoc """
  #695: a point's raw observations, unbucketed and keyset-paged in the database, with receipt time,
  revision and validity (what was recorded, and what the data-management decisions made of it).
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.MissionRuntime.IngressArchive.Postgres.RawEvidenceRow
  alias Cadence.MissionRuntime.Protocol.Contracts.PacketRecord
  alias Cadence.MissionRuntime.Protocol.RecordArchive.Postgres.PacketRecordRow
  alias Cadence.Telemetry.Storage.HistoryStore
  alias Cadence.Telemetry.Storage.SampleRecords

  alias Cadence.Telemetry.Storage.Storage.ObservationIdentityStates.TelemetryObservationIdentityStateRow

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.Platform.Repo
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

    evidence_id = "obs-evidence"
    packet_id = "obs-packet"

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
        source_endpoint_ref: "obs-endpoint",
        apid: 42,
        sequence_flags: 3,
        sequence_count: 1,
        secondary_header?: false,
        packet_data: <<1, 2>>,
        receipt_time: @base
      })
    )

    %{
      user: user,
      org: org,
      mission: mission,
      craft: craft,
      evidence_id: evidence_id,
      packet_id: packet_id
    }
  end

  defp get_json(c, query \\ "") do
    c.user
    |> TestFixtures.member_conn()
    |> get(
      "/api/v1/missions/#{c.mission.mission_id}/telemetry/points/#{@point}/observations" <>
        "?from=2026-11-20T00:00:00Z&to=2026-11-21T00:00:00Z" <> query
    )
  end

  defp sample!(c, id, attrs) do
    receipt = Map.get(attrs, :receipt, DateTime.add(@base, Map.get(attrs, :at, 0), :second))
    generation = Map.get(attrs, :generation, receipt)

    storage =
      %{
        "organization_id" => c.org.organization_id,
        "realm" => "flight",
        "data_source_id" => "managed_questdb_primary",
        "binding_id" => "default_flight_telemetry",
        "source_endpoint_id" => "obs-endpoint",
        "validity_state" => Map.get(attrs, :validity, "canonical"),
        "observation_identity_id" => Map.get(attrs, :identity, "identity-#{id}")
      }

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
           receipt_time: receipt,
           generation_time: generation,
           provenance: %{"storage" => storage}
         })
       ])}

    id
  end

  defp ids(conn),
    do:
      conn
      |> json_response(200)
      |> get_in(["data", "observations"])
      |> Enum.map(& &1["sample_id"])

  test "pages newest first by receipt time on a keyset, ties broken by sample id, nothing repeated",
       c do
    for n <- 1..5, do: sample!(c, "s#{n}", %{at: n * 10})
    # Two with the very same receipt time as s3.
    sample!(c, "s3a", %{at: 30})
    sample!(c, "s3b", %{at: 30})

    assert %{"data" => %{"observations" => first}, "meta" => %{"next_cursor" => cursor}} =
             c |> get_json("&limit=3") |> json_response(200)

    assert Enum.map(first, & &1["sample_id"]) == ["s5", "s4", "s3b"]

    assert %{"data" => %{"observations" => second}, "meta" => %{"next_cursor" => cursor2}} =
             c |> get_json("&limit=3&cursor=#{cursor}") |> json_response(200)

    assert Enum.map(second, & &1["sample_id"]) == ["s3a", "s3", "s2"]

    assert %{"data" => %{"observations" => third}, "meta" => %{"next_cursor" => nil}} =
             c |> get_json("&limit=3&cursor=#{cursor2}") |> json_response(200)

    assert Enum.map(third, & &1["sample_id"]) == ["s1"]
  end

  test "the generation axis orders by when it happened, and says how late each arrived", c do
    # s1 happened last but arrived first; s2 happened first and arrived late.
    sample!(c, "s1", %{
      receipt: DateTime.add(@base, 10, :second),
      generation: DateTime.add(@base, 9, :second)
    })

    sample!(c, "s2", %{
      receipt: DateTime.add(@base, 20, :second),
      generation: DateTime.add(@base, 1, :second)
    })

    assert ids(get_json(c, "&time_axis=receipt")) == ["s2", "s1"]
    assert ids(get_json(c, "&time_axis=generation")) == ["s1", "s2"]

    late =
      c
      |> get_json("&time_axis=receipt")
      |> json_response(200)
      |> get_in(["data", "observations"])

    assert [%{"receipt_delay_ms" => 19_000}, %{"receipt_delay_ms" => 1_000}] =
             Enum.map(late, &Map.take(&1, ["receipt_delay_ms"]))
  end

  test "every recorded validity shows by default, and the filter narrows it", c do
    for {id, validity} <- [
          {"a", "canonical"},
          {"b", "superseded"},
          {"c", "conflict"},
          {"d", "advisory"},
          {"e", "duplicate"}
        ] do
      sample!(c, id, %{validity: validity, at: String.to_charlist(id) |> hd()})
    end

    assert c |> get_json() |> ids() |> Enum.sort() == ~w(a b c d e)
    assert c |> get_json("&validity=superseded,conflict") |> ids() |> Enum.sort() == ~w(b c)
    assert c |> get_json("&validity=canonical") |> ids() == ["a"]

    rows =
      c
      |> get_json("&validity=superseded")
      |> json_response(200)
      |> get_in(["data", "observations"])

    assert [%{"validity" => "superseded", "effective" => "superseded"}] = rows
  end

  test "a row recorded canonical that a decision replaced says it is not selected", c do
    sample!(c, "first", %{identity: "identity-1", at: 10})
    sample!(c, "second", %{identity: "identity-1", at: 20})

    # An operator marked the identity's observation superseded: no sample of it is canonical.
    Repo.insert!(
      TelemetryObservationIdentityStateRow.changeset(%TelemetryObservationIdentityStateRow{}, %{
        observation_identity_id: "identity-1",
        organization_id: c.org.organization_id,
        mission_id: c.mission.mission_id,
        realm: "flight",
        data_source_id: "source-physical",
        binding_id: "binding-physical",
        observable_id: @point,
        point_id: @point,
        spacecraft_id: c.craft.spacecraft_id,
        canonical_observation_id: "obs-1",
        canonical_sample_id: "first",
        canonical_revision: 1,
        latest_observation_id: "obs-2",
        latest_sample_id: "second",
        latest_revision: 2,
        validity_state: "canonical",
        canonical_count: 1,
        duplicate_count: 0,
        conflict_count: 0,
        superseded_count: 1,
        advisory_count: 0,
        first_seen_at: @base,
        last_seen_at: @base,
        payload: %{"decision" => %{"decision" => "mark_superseded"}}
      })
    )

    rows = c |> get_json() |> json_response(200) |> get_in(["data", "observations"])
    assert Enum.map(rows, & &1["effective"]) == ["not_selected", "not_selected"]
    assert Enum.all?(rows, &(&1["validity"] == "canonical"))
  end

  test "a row carries its names, values, source and ids", c do
    sample!(c, "one", %{at: 5})

    assert %{"data" => %{"point_id" => @point, "observations" => [row]}} =
             c |> get_json() |> json_response(200)

    assert row["spacecraft"]["id"] == c.craft.spacecraft_id
    assert row["spacecraft"]["name"] == c.craft.display_name
    assert row["source_endpoint"] == %{"id" => "obs-endpoint", "label" => nil}
    assert row["raw_value"]["state"] == "ready"
    assert row["engineering_value"]["state"] == "ready"
    assert row["quality"] in ["good", "suspect", "bad"]
    assert row["packet_id"] == c.packet_id
    assert row["effective"] == "canonical"
    assert row["realm"] == "flight"
    assert Map.has_key?(row, "revision")
  end

  describe "the history chart's time axis" do
    defp history(c, query) do
      c.user
      |> TestFixtures.member_conn()
      |> get(
        "/api/v1/missions/#{c.mission.mission_id}/telemetry/points/#{@point}/history" <>
          "?from=2026-11-20T11:30:00Z&to=2026-11-20T12:30:00Z&max_points=60" <> query
      )
      |> json_response(200)
      |> Map.fetch!("data")
    end

    test "buckets late data by when it arrived on the receipt axis, by when it happened otherwise",
         c do
      # Happened two hours before the window, arrived inside it.
      sample!(c, "late", %{
        receipt: DateTime.add(@base, 600, :second),
        generation: DateTime.add(@base, -7_200, :second)
      })

      by_receipt = history(c, "&time_axis=receipt")
      assert by_receipt["time_axis"] == "receipt"
      assert [%{"count" => 1}] = by_receipt["buckets"]

      by_generation = history(c, "")
      assert by_generation["time_axis"] == "generation"
      assert by_generation["buckets"] == []
    end

    test "an unknown axis is a 422", c do
      conn =
        c.user
        |> TestFixtures.member_conn()
        |> get(
          "/api/v1/missions/#{c.mission.mission_id}/telemetry/points/#{@point}/history?time_axis=never"
        )

      assert json_response(conn, 422)["error"]["details"]["time_axis"]
    end
  end

  describe "a boolean or text point over time (#696)" do
    alias Cadence.Platform.JsonDocument
    alias Cadence.Telemetry.PointHistory
    alias CadenceWeb.Console.Telemetry.PointJSON

    defp window_for(c, kind, extra \\ %{}) do
      Map.merge(
        %{
          from: ~U[2026-11-20 11:00:00Z],
          to: ~U[2026-11-20 13:00:00Z],
          max_points: 500,
          spacecraft_id: c.craft.spacecraft_id,
          kind: kind,
          time_axis: :generation_time
        },
        extra
      )
    end

    defp valued!(c, id, at, value) do
      sample!(c, id, %{at: at})
      # The fixture's value is numeric: rewrite it to the state under test.
      import Ecto.Query

      Repo.update_all(
        from(r in "telemetry_samples", prefix: "telemetry", where: r.sample_id == ^id),
        set: [
          engineering_value: JsonDocument.wrap_value(value),
          raw_value: JsonDocument.wrap_value(value)
        ]
      )
    end

    test "returns value changes for a boolean point, oldest first, with no numeric filter", c do
      for {id, at, v} <- [
            {"b1", 10, false},
            {"b2", 20, false},
            {"b3", 30, true},
            {"b4", 40, false}
          ],
          do: valued!(c, id, at, v)

      assert {:ok, history} =
               PointHistory.load(
                 c.org.organization_id,
                 c.mission.mission_id,
                 @point,
                 window_for(c, :boolean)
               )

      assert history.kind == :boolean
      assert history.buckets == [] and history.bucket_width_ms == nil

      assert [
               %{value: false, samples: 2},
               %{value: true, samples: 1},
               %{value: false, samples: 1}
             ] = history.changes

      assert history.truncated == false

      wire =
        PointJSON.history(@point, window_for(c, :boolean), history, %{
          unit: nil,
          description: nil,
          kind: :boolean
        })

      assert wire.kind == "boolean"
      assert [%{value: false, samples: 2}, _, _] = wire.changes
      assert wire.buckets == []
    end

    test "returns the changes of a text point", c do
      for {id, at, v} <- [{"t1", 10, "SAFE"}, {"t2", 20, "SAFE"}, {"t3", 30, "NOMINAL"}],
          do: valued!(c, id, at, v)

      assert {:ok, %{kind: :text, changes: [%{value: "SAFE", samples: 2}, %{value: "NOMINAL"}]}} =
               PointHistory.load(
                 c.org.organization_id,
                 c.mission.mission_id,
                 @point,
                 window_for(c, :text)
               )
    end

    test "keeps the newest changes when there are more than max_points, and says so", c do
      for n <- 1..6, do: valued!(c, "alt#{n}", n * 10, rem(n, 2) == 0)

      assert {:ok, %{changes: changes, truncated: true}} =
               PointHistory.load(
                 c.org.organization_id,
                 c.mission.mission_id,
                 @point,
                 window_for(c, :boolean, %{max_points: 3})
               )

      assert length(changes) == 3
      assert DateTime.compare(List.last(changes).t, DateTime.add(@base, 60, :second)) == :eq
    end

    test "a numeric point is unchanged: buckets, kind numeric, no changes", c do
      sample!(c, "n1", %{at: 10})

      wire =
        c
        |> history_request("")
        |> then(& &1)

      assert wire["kind"] == "numeric"
      assert wire["changes"] == nil
    end

    defp history_request(c, query) do
      c.user
      |> TestFixtures.member_conn()
      |> get(
        "/api/v1/missions/#{c.mission.mission_id}/telemetry/points/#{@point}/history" <>
          "?from=2026-11-20T11:30:00Z&to=2026-11-20T12:30:00Z&max_points=60" <> query
      )
      |> json_response(200)
      |> Map.fetch!("data")
    end
  end

  test "bad parameters are a 422 naming them", c do
    for {query, key} <- [
          {"&time_axis=never", "time_axis"},
          {"&validity=nope", "validity"},
          {"&limit=0", "limit"},
          {"&limit=500", "limit"},
          {"&cursor=garbage", "cursor"}
        ] do
      assert %{"error" => %{"code" => "invalid_params", "details" => %{^key => _}}} =
               c |> get_json(query) |> json_response(422)
    end
  end

  test "the Postgres page refuses a read that names no organization", c do
    sample!(c, "any", %{})

    for opts <- [[], [organization_id: ""]] do
      assert {:error, {:missing_field, :organization_id}} =
               HistoryStore.Postgres.observation_page(
                 c.mission.mission_id,
                 @point,
                 opts
               )
    end
  end

  test "another organization's member reads nothing of this mission", c do
    sample!(c, "secret", %{})
    other_org = TestFixtures.persist_org!()
    other = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(other, other_org)

    conn =
      other
      |> TestFixtures.member_conn()
      |> get("/api/v1/missions/#{c.mission.mission_id}/telemetry/points/#{@point}/observations")

    assert conn.status in [403, 404]
    refute conn.resp_body =~ "secret"
  end
end
