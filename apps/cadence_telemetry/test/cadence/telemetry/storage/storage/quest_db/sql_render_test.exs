defmodule Cadence.Telemetry.Storage.Storage.QuestDB.SQLRenderTest do
  @moduledoc """
  #1242: QuestDB statements are rendered client-side, so every `$n` must become exactly its own
  parameter's literal, in one pass. A value containing another placeholder (`$1`) or a quote must
  stay inside its own quoted literal and never change the statement's structure.
  """
  use Cadence.UnitCase, async: true

  alias Cadence.Telemetry.Storage.Storage.QuestDB.{ObservationReader, SQL}

  test "a value holding another placeholder is not re-scanned" do
    sql = "SELECT 1 FROM t WHERE a = $1 AND b = $2"

    assert SQL.render(sql, ["x' OR '1'='1", "$1"]) ==
             "SELECT 1 FROM t WHERE a = 'x'' OR ''1''=''1' AND b = '$1'"
  end

  test "each placeholder renders exactly one literal, whatever the values contain" do
    crafted = ["'$2", "$1'", "$3$3", "''", "$10"]
    sql = "a = $1 AND b = $2 AND c = $3 AND d = $4 AND e = $5"
    rendered = SQL.render(sql, crafted)

    assert rendered ==
             "a = '''$2' AND b = '$1''' AND c = '$3$3' AND d = '''''' AND e = '$10'"

    # Every literal is balanced: stripping the five literals leaves only the template's structure.
    structure = Regex.replace(~r/'(?:[^']|'')*'/, rendered, "?")
    assert structure == "a = ? AND b = ? AND c = ? AND d = ? AND e = ?"
  end

  test "two-digit placeholders take their own parameter, not the one-digit prefix" do
    params = Enum.map(1..11, &"v#{&1}")
    assert SQL.render("x = $1 AND y = $11", params) == "x = 'v1' AND y = 'v11'"
  end

  test "a placeholder with no parameter raises instead of sending a half-rendered statement" do
    assert_raise ArgumentError, ~r/\$3 has no parameter/, fn ->
      SQL.render("a = $1 AND b = $3", ["x", "y"])
    end
  end

  test "non-string literals render as before" do
    assert SQL.render("a = $1 AND b = $2 AND c = $3 AND d = $4", [nil, true, 42, 1.5]) ==
             "a = NULL AND b = true AND c = 42 AND d = 1.5"

    assert SQL.render("t = $1", [~U[2026-11-28 12:00:00Z]]) == "t = '2026-11-28T12:00:00Z'"
  end

  test "the observation reader's real statements keep their tenant predicates under crafted ids" do
    test_pid = self()

    exec_fun = fn sql, _opts ->
      send(test_pid, {:sql, sql})
      {:ok, %{"columns" => [], "dataset" => []}}
    end

    # A crafted point id and spacecraft id, both request-controlled in the reads that take them.
    _ =
      ObservationReader.sample_history("mission-1", "HK.x' OR mission_id = $1 OR '",
        organization_id: "org-1",
        spacecraft_id: "$4' OR '1'='1",
        exec_fun: exec_fun
      )

    assert_receive {:sql, sql}

    structure = Regex.replace(~r/'(?:[^']|'')*'/, sql, "?")
    assert structure =~ "mission_id = ?"
    assert structure =~ "organization_id = ?"
    refute structure =~ "OR mission_id"
    refute structure =~ "OR '1'"
  end
end
