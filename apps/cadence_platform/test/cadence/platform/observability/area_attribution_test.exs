defmodule Cadence.Platform.Observability.AreaAttributionTest do
  use ExUnit.Case, async: true

  alias Cadence.Platform.Architecture.AreaMap
  alias Cadence.Platform.Observability.AreaAttribution

  test "every area's schema maps to the area" do
    for area <- AreaMap.areas() do
      name = Atom.to_string(area)

      assert AreaAttribution.of_statement(~s|SELECT s0."id" FROM "#{name}"."things" AS s0|) ==
               name

      assert AreaAttribution.of_statement(~s|INSERT INTO "#{name}"."things" ("id") VALUES ($1)|) ==
               name

      assert AreaAttribution.of_statement(~s|UPDATE "#{name}"."things" AS t0 SET "a" = $1|) ==
               name

      assert AreaAttribution.of_name(name) == name
    end
  end

  test "the first relation wins on a join across areas" do
    sql =
      ~s|SELECT t0."id" FROM "telemetry"."alarms" AS t0 | <>
        ~s|INNER JOIN "fleet"."fleet_spacecraft_directory" AS f1 ON f1."id" = t0."spacecraft_id"|

    assert AreaAttribution.of_statement(sql) == "telemetry"
  end

  test "a statement naming no area schema is unknown, never dropped" do
    for sql <- ["begin", "commit", "SELECT 1", ~s|SELECT * FROM "public"."oban_jobs"|, "", nil, 7] do
      assert AreaAttribution.of_statement(sql) == "unknown"
    end

    assert AreaAttribution.of_name("web") == "unknown"
    assert AreaAttribution.of_name("Fleet") == "unknown"
    assert AreaAttribution.of_name(nil) == "unknown"
  end

  test "a column or alias named like an area does not match, only a qualified relation" do
    assert AreaAttribution.of_statement(~s|SELECT s0."fleet" FROM "commanding"."x" AS s0|) ==
             "commanding"
  end

  test "cost: the lookup is microseconds" do
    sql = String.duplicate("x", 2_000) <> ~s| FROM "contacts"."passes" AS p0|
    AreaAttribution.of_statement(sql)
    {micros, _} = :timer.tc(fn -> for _ <- 1..20_000, do: AreaAttribution.of_statement(sql) end)
    per_query = micros / 20_000
    IO.puts("area attribution: #{Float.round(per_query, 2)} us/query (2 KB statement)")
    assert per_query < 20
  end
end
