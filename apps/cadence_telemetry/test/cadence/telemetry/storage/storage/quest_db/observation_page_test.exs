defmodule Cadence.Telemetry.Storage.Storage.QuestDB.ObservationPageTest do
  @moduledoc """
  #695: the QuestDB raw-observation page. The page is the query (a keyset predicate and a limit, no
  window loaded and cut), every value is a bound parameter, and the row's revision and observed_at
  come back. The statement is generated and read here with a stub REST client; the live run is on the
  seeded stack.
  """
  use ExUnit.Case, async: true

  alias Cadence.Telemetry.Storage.Storage.QuestDB.ObservationPage

  @opts [organization_id: "org-1", spacecraft_id: "sc-1", realm: :flight]

  test "newest first on receipt time with a keyset after the previous page" do
    after_key = {~U[2026-11-20 12:00:30.250000Z], "sample-9"}

    {sql, params} =
      ObservationPage.query(
        "mission-1",
        "HK.counter",
        @opts ++
          [
            from: ~U[2026-11-20 00:00:00Z],
            to: ~U[2026-11-21 00:00:00Z],
            after: after_key,
            limit: 101
          ]
      )

    assert sql =~ "FROM telemetry_observations"
    assert sql =~ "ORDER BY receipt_time DESC, sample_id DESC"
    assert sql =~ "LIMIT 101"
    assert sql =~ "revision"
    assert sql =~ "observed_at"
    assert sql =~ "receipt_time >= $"
    assert sql =~ "receipt_time <= $"
    assert sql =~ ~r/\(receipt_time < \$\d+ OR \(receipt_time = \$\d+ AND sample_id < \$\d+\)\)/

    # Every value is a parameter: nothing a caller sent is in the statement text.
    refute sql =~ "mission-1"
    refute sql =~ "sample-9"
    assert "sample-9" in params
    assert ~N[2026-11-20 12:00:30.250000] in params
  end

  test "the generation axis is observed_at, and the validity filter is a parameter list" do
    {sql, params} =
      ObservationPage.query(
        "mission-1",
        "HK.counter",
        @opts ++
          [
            time_axis: :generation_time,
            validity_states: ["superseded", "conflict"],
            after: {~U[2026-11-20 12:00:30Z], "s"},
            limit: 50
          ]
      )

    assert sql =~ "ORDER BY observed_at DESC, sample_id DESC"
    assert sql =~ "validity_state IN ($"
    assert sql =~ ~r/\(observed_at < \$\d+ OR \(observed_at = \$\d+ AND sample_id < \$\d+\)\)/
    assert "superseded" in params and "conflict" in params
  end

  test "an empty validity list matches nothing, and no validity filter matches all" do
    {none, _} = ObservationPage.query("m", "p", @opts ++ [validity_states: [], limit: 10])
    {all, _} = ObservationPage.query("m", "p", @opts ++ [limit: 10])

    assert none =~ "1 = 0"
    refute all =~ "validity_state IN"
  end

  test "the page size is bounded" do
    {sql, _} = ObservationPage.query("m", "p", @opts ++ [limit: 1_000_000])
    assert sql =~ "LIMIT 1000"
    {sql, _} = ObservationPage.query("m", "p", @opts)
    assert sql =~ "LIMIT 100"
  end

  test "a row's revision and observed_at are read back with its validity" do
    result = %{
      "columns" =>
        Enum.map(
          ~w(sample_id mission_id spacecraft_id point_id point_name packet_definition_id packet_definition_version packet_id evidence_id value_kind value_double quality_state generation_time receipt_time provenance_json realm data_source_id binding_id source_endpoint_id observation_identity_id validity_state revision observed_at),
          &%{"name" => &1}
        ),
      "dataset" => [
        [
          "s1",
          "m",
          "sc-1",
          "HK.counter",
          "Counter",
          "def",
          1,
          "pkt",
          "ev",
          "double",
          4.5,
          "good",
          "2026-11-20T12:00:00.000000Z",
          "2026-11-20T12:00:05.000000Z",
          "{}",
          "flight",
          "ds",
          "b",
          "ep",
          "ident",
          "superseded",
          3,
          "2026-11-20T12:00:00.000000Z"
        ]
      ]
    }

    exec = fn _sql, _opts -> {:ok, result} end

    assert {:ok, [sample]} =
             ObservationPage.page("m", "HK.counter", @opts ++ [exec_fun: exec, limit: 10])

    assert sample.provenance["storage"]["validity_state"] == "superseded"
    assert sample.provenance["storage"]["revision"] == 3
    assert sample.provenance["storage"]["observed_at"] == "2026-11-20T12:00:00.000000Z"
  end

  # #1242: a request-controlled value (here the cursor's sample id, and the spacecraft id) that
  # looks like a placeholder or carries a quote must stay one quoted literal, never rewrite another.
  test "crafted values (a cursor id with $1 and a quote) stay inside their own literals" do
    crafted = "x$1' OR '1'='1"

    exec = fn sql, _opts ->
      send(self(), {:sent, sql})
      {:ok, %{"columns" => [], "dataset" => []}}
    end

    assert {:ok, []} =
             ObservationPage.page(
               "mission-1",
               "HK.counter",
               [spacecraft_id: "sc$2'; DROP TABLE t; --"] ++
                 @opts ++
                 [
                   after: {~U[2026-11-20 12:00:30Z], crafted},
                   exec_fun: exec,
                   limit: 10
                 ]
             )

    assert_received {:sent, sql}

    # Each value is its own escaped literal; the only quotes that survive are the doubled ones.
    assert sql =~ "sample_id < 'x$1'' OR ''1''=''1'"
    assert sql =~ "spacecraft_id = 'sc$2''; DROP TABLE t; --'"
    # No statement was split or widened: one SELECT, no stray unquoted tail.
    assert length(Regex.scan(~r/SELECT /, sql)) == 1
    refute String.ends_with?(String.trim(sql), "--")
  end

  test "a read that names no organization is refused, never scoped by mission alone" do
    assert {:error, {:missing_field, :organization_id}} =
             ObservationPage.page("m", "p", realm: :flight, limit: 10)

    assert {:error, {:missing_field, :organization_id}} =
             ObservationPage.page("m", "p", organization_id: "", realm: :flight, limit: 10)
  end

  test "a replay read without its run id is refused, not widened" do
    assert {:error, {:missing_field, :replay_run_id}} =
             ObservationPage.page("m", "p", organization_id: "org-1", realm: :replay, limit: 10)
  end
end
