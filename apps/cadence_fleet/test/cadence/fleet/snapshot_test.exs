defmodule Cadence.Fleet.SnapshotTest do
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Fleet.Snapshot
  alias Cadence.Fleet.Snapshot.{EntryRow, MemberRow}
  alias Cadence.Fleet.Spacecraft.Contracts.ConfigurationInput

  setup do
    %{mission_id: mission} = configuration_mission("fleet")
    %{mission: mission}
  end

  test "stores a fleet once and reads it back by spacecraft, source and commanding", %{
    mission: mission
  } do
    entries = fleet(3)
    assert {:ok, %{"count" => 3, "sha256" => sha} = fleet} = Snapshot.store(mission, entries)
    assert {:ok, ^fleet} = Snapshot.store(mission, entries)

    metadata = Snapshot.metadata(fleet, %{"spacecraft_id" => "sc-1"})
    assert Snapshot.fleet?(metadata)
    assert Snapshot.fleet_sha256(metadata) == sha
    assert {:ok, ^entries} = Snapshot.entries(metadata)
    assert {:ok, %{"catalog_revision_id" => "cat-2"}} = Snapshot.entry(metadata, "sc-2")

    assert {:ok, %{"source_endpoint_ids" => ["src-3"]}} =
             Snapshot.entry_for_source(metadata, "src-3")

    assert {:error, :spacecraft_model_not_active} =
             Snapshot.entry_for_source(metadata, "nope")

    assert ["sc-1", "sc-2", "sc-3"] = Snapshot.spacecraft_ids(metadata)
    # The lowest commanding craft (sc-2 is not commanding), one entry.
    assert {:ok, first} = Snapshot.first_commanding_entry(metadata)
    assert first == entries["sc-1"]

    assert %{"sc-2" => "cat-2"} = Snapshot.catalog_usage(metadata)
  end

  # #56: bytewise, whatever the database's collation (en_US would give sc-a, sc-A, SC-b).
  test "a stored fleet's spacecraft ids are sorted bytewise", %{mission: mission} do
    entries =
      fleet(3)
      |> Enum.zip(["SC-b", "sc-a", "sc-A"])
      |> Map.new(fn {{_id, entry}, id} -> {id, entry} end)

    {:ok, fleet} = Snapshot.store(mission, entries)
    metadata = Snapshot.metadata(fleet, %{"spacecraft_id" => "sc-a"})

    assert Snapshot.spacecraft_ids(metadata) == ["SC-b", "sc-A", "sc-a"]

    # The first commanding craft is the lowest id bytewise too (SC-b and sc-A command; en_US
    # would put sc-A first).
    assert {:ok, first} = Snapshot.first_commanding_entry(metadata)
    assert first == entries["SC-b"]
  end

  test "an unchanged spacecraft re-uses its stored entry", %{mission: mission} do
    {:ok, _} = Snapshot.store(mission, fleet(3))
    changed = put_in(fleet(3), ["sc-1", "catalog_revision_id"], "cat-9")
    changed = put_in(changed, ["sc-1", "document", "catalog_revision_id"], "cat-9")
    {:ok, _} = Snapshot.store(mission, changed)

    assert Repo.aggregate(where(EntryRow, mission_id: ^mission), :count) == 4
    assert Repo.aggregate(where(MemberRow, mission_id: ^mission), :count) == 6
  end

  test "inline (v1) metadata is no longer a fleet" do
    metadata = %{"spacecraft_configuration_version" => 1, "spacecraft_configurations" => fleet(2)}

    refute Snapshot.fleet?(metadata)
    assert {:error, :invalid_spacecraft_model_bindings} = Snapshot.entries(metadata)
    assert {:error, :spacecraft_model_not_active} = Snapshot.entry(metadata, "sc-2")

    assert {:error, :spacecraft_model_not_active} =
             Snapshot.entry_for_source(metadata, "src-1")
  end

  test "a fleet has no size cap", %{mission: mission} do
    assert {:ok, %{"count" => 2_100}} = Snapshot.store(mission, fleet(2_100))
  end

  test "invalid fleets are refused before anything is stored", %{mission: mission} do
    duplicate_source = put_in(fleet(2), ["sc-2", "source_endpoint_ids"], ["src-1"])

    assert {:error, :invalid_spacecraft_model_bindings} =
             Snapshot.store(mission, duplicate_source)

    assert {:error, :invalid_spacecraft_model_bindings} = Snapshot.store(mission, %{})
    assert Repo.aggregate(where(MemberRow, mission_id: ^mission), :count) == 0
  end

  # QA-2102: which model revisions a fleet runs, and which craft are on given ones, from SQL over
  # the members: the first never returns a row per craft, the second only the craft asked about.
  test "the revisions a fleet runs, and the craft on some of them", %{mission: mission} do
    revisions = %{
      "sc-1" => "model-1",
      "sc-2" => "model-2",
      "sc-3" => "model-1",
      "sc-4" => "model-3"
    }

    entries =
      for {id, entry} <- fleet(4), into: %{} do
        {id, put_in(entry, ["mission_model", "revision_id"], revisions[id])}
      end

    {:ok, %{"sha256" => sha}} = Snapshot.store(mission, entries)

    org =
      Repo.one!(
        from(m in "missions",
          prefix: "platform",
          where: m.mission_id == ^mission,
          select: m.organization_id
        )
      )

    assert %{^sha => ["model-1", "model-2", "model-3"]} =
             Snapshot.distinct_revisions(org, mission, [sha])

    assert Snapshot.spacecraft_on_revisions(org, mission, sha, ["model-1", "model-3"]) ==
             %{"model-1" => ["sc-1", "sc-3"], "model-3" => ["sc-4"]}

    assert Snapshot.spacecraft_on_revisions(org, mission, sha, ["model-9"]) == %{}
    assert Snapshot.spacecraft_on_revisions(org, mission, sha, []) == %{}
  end

  # QA-14001: with no statistics yet (a fleet just stored, as an approval reads it), the planner
  # read the entry table by mission alone and kept the entry key as a join filter, which discards
  # n(n-1)/2 rows at n craft. Each member's entry is now looked up by the key, at any fleet size.
  test "the entry of each member is read by its key, as an index condition, at both sizes" do
    for size <- [4, 40] do
      %{mission_id: mission} = configuration_mission("snapshot-plan-#{size}")
      {:ok, fleet} = Snapshot.store(mission, fleet(size))
      metadata = Snapshot.metadata(fleet, %{"spacecraft_id" => "sc-1"})

      {{:ok, entries}, query} = with_one_query(fn -> Snapshot.entries(metadata) end)
      assert map_size(entries) == size

      plan = explain(query)

      assert keyed_lookup?(plan), "no keyed lookup of the entry: #{inspect(plan)}"

      refute join_filter?(plan), "the entry key is a join filter: #{inspect(plan)}"
    end
  end

  defp with_one_query(fun) do
    owner = self()
    handler = make_ref()

    :ok =
      :telemetry.attach(
        handler,
        [:cadence, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if self() == owner, do: send(owner, {handler, metadata})
        end,
        nil
      )

    try do
      result = fun.()
      assert_receive {^handler, query}
      refute_received {^handler, _}
      {result, query}
    after
      :telemetry.detach(handler)
    end
  end

  # Sequential scans off: a handful of rows is always cheapest to scan, so the question the plan
  # answers is how the entry key is used when the planner does use the index.
  defp explain(%{query: sql, params: params}) do
    Repo.query!("SET LOCAL enable_seqscan = off")
    Repo.query!("PREPARE snapshot_entries_probe AS " <> sql)

    try do
      %{rows: [[explain]]} =
        Repo.query!(
          """
          SELECT 'EXPLAIN (FORMAT JSON) EXECUTE snapshot_entries_probe('
            || string_agg(quote_literal(value), ', ' ORDER BY position) || ')'
          FROM unnest($1::text[]) WITH ORDINALITY AS parameters(value, position)
          """,
          [Enum.map(params, &to_string/1)]
        )

      %{rows: [[[%{"Plan" => plan}]]]} = Repo.query!(explain)
      plan
    after
      Repo.query!("DEALLOCATE snapshot_entries_probe")
    end
  end

  defp nodes(plan), do: [plan | Enum.flat_map(Map.get(plan, "Plans", []), &nodes/1)]

  # A lookup (a Limit over an index scan) whose index condition holds the entry sha of the member.
  defp keyed_lookup?(plan) do
    plan
    |> nodes()
    |> Enum.filter(&(&1["Node Type"] == "Limit"))
    |> Enum.any?(fn limit ->
      limit
      |> nodes()
      |> Enum.any?(&String.contains?(Map.get(&1, "Index Cond", ""), "entry_sha256"))
    end)
  end

  defp join_filter?(plan),
    do: Enum.any?(nodes(plan), &String.contains?(Map.get(&1, "Join Filter", ""), "entry_sha256"))

  defp fleet(count) do
    Map.new(1..count, fn n ->
      catalog = "cat-#{n}"
      commanding = rem(n, 2) == 1

      document =
        Map.merge(ConfigurationInput.empty(), %{
          "catalog_revision_id" => catalog,
          "commanding_enabled" => commanding
        })

      {"sc-#{n}",
       %{
         "configuration_revision_id" => "rev-#{n}",
         "configuration_version" => 1,
         "catalog_revision_id" => catalog,
         "commanding_enabled" => commanding,
         "document" => document,
         "mission_model" => %{
           "revision_id" => "model-1",
           "content_sha256" => "abc",
           "plans" => %{}
         },
         "source_endpoint_ids" => ["src-#{n}"],
         "telemetry_capability_ids" => []
       }}
    end)
  end
end
