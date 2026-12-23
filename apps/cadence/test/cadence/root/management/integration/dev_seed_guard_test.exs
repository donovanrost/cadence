# planes:home root
defmodule Cadence.Integration.DevSeedGuardTest do
  @moduledoc """
  #250 (the user's ruling, 2026-11-26): dev seeds may approve, execute and activate, but only
  through the public domain functions, acting as seeded dev accounts. They never write a decision
  or approval row themselves.

  Every `dev/**/*.exs` (the chaos lab included) is parsed, never run. A reference to a decision
  table's schema module, or a string naming a decision table (raw SQL), fails the test. The
  decision tables are `Governance.DecisionRecord.tables/0`, the same list the append-only
  triggers guard, so a new decision table is covered without editing this file. The triggers
  already refuse UPDATE and DELETE; this covers INSERT.

  A bypass inside `lib/` (an approval-skipping or system-actor path) is a product bug, not a seed
  rule: it belongs under #721 (#19 is the known one).
  """
  use ExUnit.Case, async: true

  alias Cadence.Fleet.Governance.Contracts.DecisionRecord

  @dev Path.expand("../../../../../../../dev", __DIR__)

  # DEC-T5-1 (QA-MS201): the aged-history builder (`dev/aged/`) fabricates 30 days of past rows by
  # COPY for the QA instruments; it never decides. It is exempt by this rule and no other: only
  # files under `dev/aged/`, only these three decision tables, only by table name (a schema module
  # is never exempt), and the builder takes its database from the stack's own env.
  @aged_dir "aged/"
  @aged_tables ~w(command_approvals mission_config_revisions provider_change_approvals)

  test "no dev seed writes a decision or approval row directly" do
    names = decision_names()

    hits =
      for file <- seed_files(),
          hit <- scan(File.read!(Path.join(@dev, file)), names),
          do: Map.put(hit, :file, file)

    hits = hits |> Enum.map(&Map.take(&1, [:file, :kind, :name])) |> violations()

    assert hits == [],
           "dev seeds decide only through public domain functions (#250): " <> inspect(hits)
  end

  test "the aged builder is exempt for its three tables and nothing else" do
    names = %{
      tables: MapSet.new(@aged_tables ++ ["command_requests_decisions"]),
      schemas: MapSet.new(["CommandApprovalRow"])
    }

    hit = fn file, source -> for h <- scan(source, names), do: Map.put(h, :file, file) end

    # The three tables, written from dev/aged/, pass.
    for table <- @aged_tables do
      assert [%{name: ^table}] = hit.("aged/build.exs", ~s|"#{table}"|)
      assert "aged/build.exs" |> hit.(~s|"#{table}"|) |> violations() == []
    end

    # A fourth decision table named in dev/aged/ fails.
    assert [%{file: "aged/build.exs", name: "command_requests_decisions"}] =
             "aged/build.exs" |> hit.(~s|"command_requests_decisions"|) |> violations()

    # A schema module named in dev/aged/ fails: the exemption is by table name only.
    assert [%{kind: :schema}] =
             "aged/build.exs" |> hit.("%CommandApprovalRow{}") |> violations()

    # The same three tables named anywhere else (seed, chaos lab, a lookalike directory) fail.
    for file <- [
          "seed/earendil.exs",
          "chaos/lab.exs",
          "dashboard_ops_demo.exs",
          "aged_copy/build.exs",
          "x/aged/build.exs"
        ],
        table <- @aged_tables do
      assert [%{file: ^file, name: ^table}] = file |> hit.(~s|"#{table}"|) |> violations()
    end
  end

  test "the aged builder takes its database from the stack's own env, never a URL or remote host" do
    source = File.read!(Path.join(@dev, "aged/build.exs"))
    assert source =~ ~s|System.fetch_env!("CADENCE_DEV_DATABASE")|
    assert source =~ ~s|"-h", "localhost"|
    refute source =~ ~r/DATABASE_URL|postgres(ql)?:\/\//
  end

  test "the guard sees every decision table and the seed tree" do
    %{tables: tables, schemas: schemas} = decision_names()
    assert tables == MapSet.new(DecisionRecord.tables())
    # Every decision table has a schema module the scan knows by name.
    assert MapSet.size(schemas) >= length(DecisionRecord.tables())
    assert "seed/earendil.exs" in seed_files()
  end

  test "the scanner flags a decision schema and raw SQL, not a public call" do
    names = %{
      tables: MapSet.new(["command_approvals"]),
      schemas: MapSet.new(["CommandApprovalRow"])
    }

    assert [%{kind: :schema, name: "CommandApprovalRow"}] =
             scan("Repo.insert(%Cadence.Commanding.Queue.CommandApprovalRow{})", names)

    assert [%{kind: :table, name: "command_approvals"}] =
             scan(~s|Repo.query!("INSERT INTO commanding.command_approvals VALUES (1)")|, names)

    assert scan("MissionModels.approve(scope, mission, revision, reason)", names) == []
  end

  # Hits the rule does not exempt: the aged builder may name its three tables, nothing more.
  defp violations(hits) do
    Enum.reject(hits, fn hit ->
      String.starts_with?(hit.file, @aged_dir) and hit.kind == :table and hit.name in @aged_tables
    end)
  end

  defp decision_names do
    tables = MapSet.new(DecisionRecord.tables())

    # The decision tables span the apps: Fleet's, Contacts', Contact planning's, Commanding's, Management's, Control's.
    modules =
      Enum.flat_map(
        ~w(cadence_fleet cadence_contacts cadence_contact_planning cadence_commanding cadence)a,
        &Application.spec(&1, :modules)
      )

    schemas =
      for module <- modules,
          Code.ensure_loaded?(module),
          function_exported?(module, :__schema__, 1),
          module.__schema__(:source) in tables,
          into: MapSet.new(),
          do: module |> Module.split() |> List.last()

    %{tables: tables, schemas: schemas}
  end

  defp seed_files do
    @dev
    |> Path.join("**/*.exs")
    |> Path.wildcard()
    |> Enum.map(&Path.relative_to(&1, @dev))
    |> Enum.sort()
  end

  defp scan(source, names) do
    {_ast, hits} =
      source
      |> Code.string_to_quoted!(columns: false)
      |> Macro.prewalk([], fn node, acc -> {node, hit(node, names) ++ acc} end)

    Enum.reverse(hits)
  end

  defp hit({:__aliases__, meta, parts}, %{schemas: schemas}) when is_list(parts) do
    name = parts |> List.last() |> to_string()
    if name in schemas, do: [%{kind: :schema, name: name, line: meta[:line]}], else: []
  end

  defp hit(string, %{tables: tables}) when is_binary(string) do
    for table <- tables, string =~ ~r/\b#{table}\b/, do: %{kind: :table, name: table}
  end

  defp hit(_node, _names), do: []
end
