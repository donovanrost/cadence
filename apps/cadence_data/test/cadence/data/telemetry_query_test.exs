defmodule Cadence.Data.TelemetryQueryTest do
  use Cadence.DataCase, async: true

  alias Cadence.Data.Telemetry.HistoryStore
  alias Cadence.Data.TelemetryQuery, as: TelemetryQuery
  alias Cadence.Data.TelemetryQuery.Contracts.{Query, Result, SampleQuery, Target}
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.TestSupport.PhysicalSampleFixtures
  alias Cadence.TestSupport.TelemetryStub

  @from ~U[2026-06-17 12:00:00Z]
  @to ~U[2026-06-17 12:05:00Z]

  def fetch_sample(query, opts), do: Keyword.fetch!(opts, :reply).(query, opts)

  defp sample(point_id, sample_id, receipt_time \\ @from, provenance \\ %{}) do
    %Sample{
      sample_id: sample_id,
      mission_id: "mission-1",
      point_id: point_id,
      receipt_time: receipt_time,
      provenance: provenance
    }
  end

  defp query(kind, overrides \\ []) do
    struct!(
      %Query{
        kind: kind,
        organization_id: "org-1",
        mission_id: "mission-1",
        point_ids: ["A", "B"],
        realm: :flight,
        spacecraft_id: "sc-1",
        source_endpoint_ids: ["ep-1"]
      },
      overrides
    )
  end

  defp target(funs, overrides \\ []) do
    stub = TelemetryStub.source_opts(funs)

    struct!(
      %Target{
        data_source_id: "source-1",
        binding_id: "binding-1",
        dataset: "flight",
        history_store_policy: stub[:history_store_policy],
        current_value_store_policy: stub[:current_value_store_policy]
      },
      overrides
    )
  end

  defp recording(parent, tag, reply) do
    fn organization_id, mission_id, point_id, opts ->
      send(parent, {tag, organization_id, mission_id, point_id, opts})
      reply.(point_id)
    end
  end

  describe "history" do
    test "reads each point once with the compiled store options, in point order" do
      history =
        recording(self(), :history, fn point_id ->
          {:ok, %{samples: [sample(point_id, "s-#{point_id}")], diagnostics: %{d: point_id}}}
        end)

      query =
        query(:history,
          time_axis: :receipt_time,
          from: @from,
          to: @to,
          limit: 250,
          order: :desc,
          selection_view: "all_revisions",
          validity_state: "conflict"
        )

      target =
        target([history_fun: history],
          http_endpoint: "http://tsdb",
          headers: [{"authorization", "Bearer x"}],
          connection_profile: %{kind: :byo}
        )

      assert {:ok, %Result{kind: :history, points: [a, b]}} = TelemetryQuery.run(query, target)

      assert a.point_id == "A" and a.diagnostics == %{d: "A"}
      assert [%Sample{sample_id: "s-A"}] = a.samples
      assert b.point_id == "B"

      assert_receive {:history, "org-1", "mission-1", "A", opts}
      assert_receive {:history, "org-1", "mission-1", "B", _opts}
      refute_receive {:history, _, _, _, _}

      assert opts[:realm] == :flight
      assert opts[:data_source_id] == "source-1"
      assert opts[:source_binding_id] == "binding-1"
      assert opts[:dataset] == "flight"
      assert opts[:spacecraft_id] == "sc-1"
      assert opts[:source_endpoint_ids] == ["ep-1"]
      assert opts[:limit] == 250
      assert opts[:order] == :desc
      assert opts[:time_axis] == :receipt_time
      assert opts[:from_receipt_time] == @from
      assert opts[:to_receipt_time] == @to
      refute Keyword.has_key?(opts, :from_observed_at)
      assert opts[:selection_view] == "all_revisions"
      assert opts[:validity_state] == :conflict
      assert opts[:http_endpoint] == "http://tsdb"
      assert opts[:headers] == [{"authorization", "Bearer x"}]
      assert opts[:source_connection_profile] == %{kind: :byo}
      refute Keyword.has_key?(opts, :replay_run_id)
      refute Keyword.has_key?(opts, :source_connection_material)
    end

    test "generation time bounds go out as observed-at bounds" do
      history =
        recording(self(), :history, fn _point_id -> {:ok, %{samples: [], diagnostics: %{}}} end)

      query = query(:history, point_ids: ["A"], time_axis: :generation_time, from: @from, to: @to)
      assert {:ok, _result} = TelemetryQuery.run(query, target(history_fun: history))

      assert_receive {:history, _, _, _, opts}
      assert opts[:time_axis] == :generation_time
      assert opts[:from_observed_at] == @from
      assert opts[:to_observed_at] == @to
      refute Keyword.has_key?(opts, :from_receipt_time)
    end

    test "halts at the first failing point and names it" do
      history =
        recording(self(), :history, fn
          "A" -> {:error, :boom}
          point_id -> {:ok, %{samples: [sample(point_id, "s")], diagnostics: %{}}}
        end)

      query = query(:history, time_axis: :receipt_time, limit: 10, order: :asc)

      assert {:error, %{point_id: "A", reason: :boom}} =
               TelemetryQuery.run(query, target(history_fun: history))

      assert_receive {:history, _, _, "A", _}
      refute_receive {:history, _, _, "B", _}
    end

    test "a store reply of the wrong shape is an invalid history result" do
      history = recording(self(), :history, fn _point_id -> :nonsense end)
      query = query(:history, point_ids: ["A"], time_axis: :receipt_time)

      assert {:error, %{point_id: "A", reason: {:invalid_history_result, :nonsense}}} =
               TelemetryQuery.run(query, target(history_fun: history))
    end

    test "a sample without an observation identity reads no identity states" do
      history =
        recording(self(), :history, fn point_id ->
          {:ok, %{samples: [sample(point_id, "s")], diagnostics: %{}}}
        end)

      query = query(:history, time_axis: :receipt_time)

      assert {:ok, %Result{identity_states: states, points: points}} =
               TelemetryQuery.run(query, target(history_fun: history))

      assert states == %{}
      assert Enum.all?(points, &(&1.identity_ids == []))
    end

    test "collects the observation identity ids of each point's samples" do
      history =
        recording(self(), :history, fn
          "A" ->
            {:ok,
             %{
               samples: [
                 sample("A", "s1", @from, %{"storage" => %{"observation_identity_id" => "id-1"}}),
                 sample("A", "s2", @to, %{"observation_identity_id" => "id-2"})
               ],
               diagnostics: %{}
             }}

          _other ->
            {:ok, %{samples: [], diagnostics: %{}}}
        end)

      query = query(:history, point_ids: ["A"], time_axis: :receipt_time)

      assert {:ok, %Result{identity_states: states, points: [%{identity_ids: ids}]}} =
               TelemetryQuery.run(query, target(history_fun: history))

      # One batch read of the identity states; no rows exist for these identities.
      assert ids == ["id-1", "id-2"]
      assert states == %{}
    end
  end

  describe "latest" do
    test "reads the current value of each point" do
      latest =
        recording(self(), :latest, fn point_id -> sample(point_id, "latest-#{point_id}") end)

      query = query(:latest)

      assert {:ok, %Result{kind: :latest, points: [a, b]}} =
               TelemetryQuery.run(query, target(latest_fun: latest))

      assert [%Sample{sample_id: "latest-A"}] = a.samples
      assert [%Sample{sample_id: "latest-B"}] = b.samples

      assert_receive {:latest, "org-1", "mission-1", "A", opts}
      assert opts[:source_endpoint_ids] == ["ep-1"]
      refute Keyword.has_key?(opts, :limit)
      refute Keyword.has_key?(opts, :to_receipt_time)
    end

    test "a point with no current value has no samples" do
      latest = recording(self(), :latest, fn _point_id -> nil end)

      assert {:ok, %Result{points: [%{samples: []}, %{samples: []}]}} =
               TelemetryQuery.run(query(:latest), target(latest_fun: latest))
    end

    test "an as-of bound reads one newest history row instead of the current value" do
      latest = recording(self(), :latest, fn point_id -> sample(point_id, "as-of") end)
      query = query(:latest, point_ids: ["A"], to: @to)

      assert {:ok, %Result{points: [%{samples: [%Sample{sample_id: "as-of"}]}]}} =
               TelemetryQuery.run(query, target(latest_fun: latest))

      assert_receive {:latest, "org-1", "mission-1", "A", opts}
      assert opts[:to_receipt_time] == @to
    end

    test "a replay reads history" do
      latest = recording(self(), :latest, fn point_id -> sample(point_id, "replayed") end)
      query = query(:latest, point_ids: ["A"], replay_run_id: "run-1")

      assert {:ok, %Result{points: [%{samples: [%Sample{sample_id: "replayed"}]}]}} =
               TelemetryQuery.run(query, target(latest_fun: latest))

      assert_receive {:latest, _, _, "A", opts}
      assert opts[:replay_run_id] == "run-1"
    end
  end

  describe "decimated" do
    test "reads envelope buckets per point with the decimation options" do
      decimated =
        recording(self(), :decimated, fn point_id ->
          {:ok, %{buckets: [%{point: point_id}], diagnostics: %{native?: true}}}
        end)

      query =
        query(:decimated,
          time_axis: :receipt_time,
          from: @from,
          to: @to,
          limit: 100,
          order: :asc,
          target_points: 50,
          bucket_width_ms: 1_000
        )

      assert {:ok, %Result{kind: :decimated, points: [a, _b]}} =
               TelemetryQuery.run(query, target(decimated_history_fun: decimated))

      assert a.buckets == [%{point: "A"}]
      assert a.diagnostics == %{native?: true}

      assert_receive {:decimated, _, _, "A", opts}
      assert opts[:target_points] == 50
      assert opts[:bucket_width_ms] == 1_000
      assert opts[:decimation] == :native_min_max_envelope
    end

    test "a failing bucket read is the query's failure" do
      decimated = recording(self(), :decimated, fn _point_id -> {:error, :no_native} end)
      query = query(:decimated, time_axis: :receipt_time)

      assert {:error, %{point_id: "A", reason: :no_native}} =
               TelemetryQuery.run(query, target(decimated_history_fun: decimated))
    end
  end

  describe "watermark" do
    test "aggregates the receipt-time watermarks of the points" do
      watermark =
        recording(self(), :watermark, fn
          "A" ->
            {:ok,
             %{
               confidence: :authoritative,
               complete_through: ~U[2026-06-17 12:04:00Z],
               latest_receipt_time: ~U[2026-06-17 12:03:00Z],
               retention_starts_at: ~U[2026-06-17 11:00:00Z]
             }}

          "B" ->
            %{
              confidence: :best_effort,
              complete_through: ~U[2026-06-17 12:02:00Z],
              latest_receipt_time: ~U[2026-06-17 12:04:30Z],
              retention_starts_at: ~U[2026-06-17 10:00:00Z]
            }
        end)

      query = query(:watermark, from: @from, to: @to)

      assert {:ok, %Result{kind: :watermark, watermark: aggregate, points: [a, b]}} =
               TelemetryQuery.run(query, target(watermark_fun: watermark))

      assert aggregate == %{
               confidence: :best_effort,
               complete_through: ~U[2026-06-17 12:02:00Z],
               latest_receipt_time: ~U[2026-06-17 12:04:30Z],
               retention_starts_at: ~U[2026-06-17 10:00:00Z]
             }

      assert a.watermark.confidence == :authoritative
      assert b.watermark.confidence == :best_effort

      assert_receive {:watermark, _, _, "A", opts}
      assert opts[:from_receipt_time] == @from
      assert opts[:to_receipt_time] == @to
    end

    test "one point without a watermark makes the aggregate unknown" do
      watermark =
        recording(self(), :watermark, fn
          "A" -> {:ok, %{confidence: :authoritative, complete_through: @to}}
          "B" -> {:error, :down}
        end)

      assert {:ok, %Result{watermark: aggregate, points: [_a, b]}} =
               TelemetryQuery.run(query(:watermark), target(watermark_fun: watermark))

      assert aggregate.confidence == :unknown
      assert aggregate.complete_through == nil
      assert b.watermark == %{confidence: :unknown, error: inspect(:down)}
    end
  end

  describe "inspect_sample" do
    test "looks the exact sample up through the captured policy and reports its tenant" do
      physical_query = PhysicalSampleFixtures.query()
      sample = PhysicalSampleFixtures.sample()

      reply = fn actual, opts ->
        assert actual == physical_query
        assert opts[:http_endpoint] == "http://tsdb"
        {:ok, %{organization_id: physical_query.organization_id, sample: sample}}
      end

      policy = HistoryStore.policy(module: __MODULE__, reply: reply)
      target = %Target{history_store_policy: policy, http_endpoint: "http://tsdb"}

      assert {:ok, %{organization_id: organization_id, sample: ^sample}} =
               TelemetryQuery.inspect_sample(SampleQuery.new(physical_query), target)

      assert organization_id == physical_query.organization_id
    end

    test "without a captured policy there is no lookup" do
      assert {:error, :missing_physical_sample_policy} =
               TelemetryQuery.inspect_sample(
                 SampleQuery.new(PhysicalSampleFixtures.query()),
                 %Target{}
               )
    end
  end
end
