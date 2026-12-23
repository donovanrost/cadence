defmodule Cadence.History.SchemaDriftTest do
  @moduledoc """
  The recipe writes tables by name, outside the product's schemas. This test reads the area baselines
  and fails when a column the recipe emits is gone, or a NOT NULL column without a default is not
  supplied. (A change in what a column means is not caught; see the package README.)
  """
  use ExUnit.Case, async: true

  alias Cadence.History.{Context, Profile, World}

  @root Path.expand("../../..", __DIR__)

  setup_all do
    profile = Profile.with_days(Profile.load!(Path.join(@root, "dev/aged/profile.json")), 9)
    ctx = Context.fixture(6, ~N[2026-11-18 00:00:00], ~N[2026-11-26 20:00:00])
    tables = World.merge(for d <- 0..8, do: World.day(profile, ctx, d).tables)
    %{tables: tables, schema: baseline_columns()}
  end

  test "every emitted column exists and every required column is supplied", %{
    tables: tables,
    schema: schema
  } do
    assert map_size(tables) >= 40

    for {table, [row | _]} <- tables do
      columns = Map.fetch!(schema, table)
      emitted = row |> Map.keys() |> Enum.map(&Atom.to_string/1)

      assert emitted -- Map.keys(columns) == [],
             "#{table}: unknown columns #{inspect(emitted -- Map.keys(columns))}"

      required = for {name, %{null: false, default: false}} <- columns, do: name

      assert required -- emitted == [],
             "#{table}: required columns not supplied #{inspect(required -- emitted)}"
    end
  end

  # %{"schema.table" => %{"column" => %{null: bool, default: bool}}}, from `CREATE TABLE` blocks and
  # the `ADD COLUMN` clauses of the areas' later migrations.
  defp baseline_columns do
    Enum.reduce(added_columns(), created_columns(), fn {table, name, rest}, schema ->
      column = %{
        null: not String.contains?(rest, "NOT NULL"),
        default: String.contains?(rest, "DEFAULT")
      }

      Map.update!(schema, table, &Map.put(&1, name, column))
    end)
  end

  defp added_columns do
    paths = Path.wildcard(Path.join(@root, "apps/*/priv/repo/*/migrations/*.exs"))

    blocks =
      for path <- paths,
          [table, clauses] <-
            Regex.scan(~r/ALTER TABLE ([a-z_]+\.[a-z_]+)\n(.*?)\n\s*"""/s, File.read!(path),
              capture: :all_but_first
            ),
          [_, name, rest] <- Regex.scan(~r/ADD COLUMN ([a-z0-9_]+) ([^\n]*)/, clauses) do
        {table, name, rest}
      end

    # One-line `execute("ALTER TABLE t ADD COLUMN c type")`, as R103's migration writes it; a later
    # `ALTER COLUMN c SET NOT NULL` of the same table and column makes it required.
    singles =
      for path <- paths,
          source = File.read!(path),
          [_, table, name, rest] <-
            Regex.scan(
              ~r/"ALTER TABLE ([a-z_]+\.[a-z_]+) ADD COLUMN ([a-z0-9_]+) ([^"]*)"/,
              source
            ) do
        required? = source =~ ~r/#{table} ALTER COLUMN #{name} SET NOT NULL/
        {table, name, if(required?, do: rest <> " NOT NULL", else: rest)}
      end

    blocks ++ singles
  end

  defp created_columns do
    for path <- Path.wildcard(Path.join(@root, "apps/*/priv/repo/*/baseline.sql")),
        block <-
          Regex.scan(~r/CREATE TABLE ([a-z_]+\.[a-z_]+) \(\n(.*?)\n\)/s, File.read!(path),
            capture: :all_but_first
          ),
        into: %{} do
      [table, body] = block

      columns =
        for line <- String.split(body, "\n"),
            [_, name, rest] <- [Regex.run(~r/^    "?([a-z0-9_]+)"? (.*)$/, line)],
            name not in ["CONSTRAINT"],
            into: %{} do
          {name,
           %{
             null: not String.contains?(rest, "NOT NULL"),
             default: String.contains?(rest, "DEFAULT")
           }}
        end

      {table, columns}
    end
  end
end
