defmodule Cadence.Fleet.Governance.BindingSetReadTest do
  @moduledoc """
  QA-1901: the reads that describe the active binding set (the point catalog, the spacecraft
  switches and configuration entries) must not expand and hash every rule of the mission.
  `fetch_binding_set_packets/4` reads a membership version's packet definitions from its members
  and templates; `Active.load/1` reads no binding set. The full fetch keeps its recompute (CB-9,
  DEC-R2-1).

  The cost is counted in work, never in time: a trace of `BindingSetStorage.expand/2` (how many
  members one read expands) and of `BindingSet.content_sha256/1` (how often one read hashes).
  `async: false`: the sandbox is shared, as in the storage tests, and a trace pattern is global.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.Governance.BindingSetStorage
  alias Cadence.Fleet.Governance.Persistence, as: GovernancePersistence
  alias Cadence.Fleet.SpacecraftConfiguration.Active
  alias Cadence.Fleet.SpacecraftSwitches
  alias Cadence.Models.PacketDefinitions
  alias Cadence.TestSupport.BindingFleet

  @org "org-binding-read"
  @mission "mission-binding-read"

  setup do
    persist_mission_scope(@org, @mission)
    BindingFleet.persist_endpoints!(@org, @mission, 20)
    :ok
  end

  describe "fetch_binding_set_packets/4" do
    test "expands one sample per template, however many spacecraft the version has" do
      for {id, craft} <- [{"small", 2}, {"large", 20}] do
        assert {:ok, _} = Governance.persist_binding_set(@org, fleet(id, 1, craft))
      end

      {{:ok, small}, small_work} = traced(fn -> packets("small") end)
      {{:ok, large}, large_work} = traced(fn -> packets("large") end)

      {{:ok, _set}, full_work} =
        traced(fn -> Governance.fetch_binding_set(@org, @mission, "large", 1) end)

      # Craft 1 handles one APID fewer, so a fleet of two or more has two templates, and the
      # mission-scoped instance is a third.
      assert small_work.expanded_members == large_work.expanded_members
      assert large_work.expanded_members <= 3
      assert large_work.hashes == 0
      assert length(small) == length(large)

      # The full fetch is the work the read no longer does: the whole expansion, and one hash.
      assert full_work.loads == 1
      assert full_work.hashes == 1
      assert large_work.loads == 0
    end

    test "names the packet definitions the full read's instances carry" do
      assert {:ok, _} = Governance.persist_binding_set(@org, fleet("fleet", 1, 6))

      assert {:ok, _} =
               Governance.persist_binding_set(
                 @org,
                 fleet("versioned", 1, 6, packet_version: %{43 => 2})
               )

      for id <- ["fleet", "versioned"] do
        {:ok, set} = Governance.fetch_binding_set(@org, @mission, id, 1)
        assert {:ok, packets} = packets(id)
        assert packets == distinct_packets(set)
      end

      # The mission-scoped instance and both versions of a packet are there.
      {:ok, packets} = packets("versioned")
      assert Enum.any?(packets, &(&1.apid == 99))

      assert for(p <- packets, p.apid == 43, do: p.version) == [1, 2] or
               for(p <- packets, p.apid == 43, do: p.version) == [2]
    end

    test "reads a rows-form version as the full read does" do
      assert :ok = persist_as_rows(fleet("old", 1, 3))
      {:ok, set} = Governance.fetch_binding_set(@org, @mission, "old", 1)
      assert {:ok, packets} = packets("old")
      assert packets == distinct_packets(set)
      assert packets != []
    end

    test "is refused when a member was added after the version was written" do
      assert {:ok, _} = Governance.persist_binding_set(@org, fleet("fleet", 1, 6))
      row = Repo.get_by!(Governance.BindingSetRow, mission_id: @mission, binding_set_id: "fleet")

      %{rows: [[sha]]} =
        Repo.query!("SELECT artifact_sha256 FROM fleet.governed_binding_set_members LIMIT 1")

      Repo.insert_all(
        "governed_binding_set_members",
        [
          %{
            binding_set_row_id: row.id,
            organization_id: @org,
            mission_id: @mission,
            artifact_sha256: sha,
            source_endpoint_ref: BindingFleet.endpoint(11),
            inserted_at: DateTime.utc_now()
          }
        ],
        prefix: "fleet"
      )

      assert {:error, :binding_set_members_mismatch} = packets("fleet")
    end

    test "is refused when an artifact no longer hashes to its key" do
      assert {:ok, _} = Governance.persist_binding_set(@org, fleet("fleet", 1, 6))
      Repo.query!("ALTER TABLE fleet.governed_binding_artifacts DISABLE TRIGGER USER")

      %{rows: [[sha]]} =
        Repo.query!("SELECT artifact_sha256 FROM fleet.governed_binding_artifacts LIMIT 1")

      Repo.query!(
        "UPDATE fleet.governed_binding_artifacts SET template = $2 WHERE artifact_sha256 = $1",
        [sha, %{"instances" => [], "rules" => []}]
      )

      assert {:error, {:binding_artifact_tampered, ^sha}} = packets("fleet")
    end

    test "is not found for a version that does not exist" do
      assert {:error, :binding_set_not_found} = packets("nothing")
    end
  end

  describe "fetch_binding_set_for_endpoint/5 (QA-3401)" do
    defp slice(set, endpoint) do
      instances = Enum.filter(set.capability_instances, &(&1.source_endpoint_ref == endpoint))
      ids = MapSet.new(instances, & &1.capability_instance_id)
      rules = Enum.filter(set.rules, &MapSet.member?(ids, &1.capability_instance_id))
      {instances, rules}
    end

    test "is the full set's slice for that endpoint, expanding only its member, hashing nothing" do
      assert {:ok, _} = Governance.persist_binding_set(@org, fleet("big", 1, 20))
      {:ok, full} = Governance.fetch_binding_set(@org, @mission, "big", 1)
      endpoint = BindingFleet.endpoint(7)

      {{:ok, set}, work} =
        traced(fn ->
          Governance.fetch_binding_set_for_endpoint(@org, @mission, "big", 1, endpoint)
        end)

      {instances, rules} = slice(full, endpoint)
      assert instances != [] and rules != []
      assert set.capability_instances == instances
      assert set.rules == rules
      assert work == %{expanded_members: 1, loads: 0, hashes: 0}
    end

    test "the work does not grow with the number of endpoints in the version" do
      for {id, craft} <- [{"small", 2}, {"large", 20}] do
        assert {:ok, _} = Governance.persist_binding_set(@org, fleet(id, 1, craft))
      end

      endpoint = BindingFleet.endpoint(1)

      {_, small} =
        traced(fn ->
          Governance.fetch_binding_set_for_endpoint(@org, @mission, "small", 1, endpoint)
        end)

      {_, large} =
        traced(fn ->
          Governance.fetch_binding_set_for_endpoint(@org, @mission, "large", 1, endpoint)
        end)

      assert small == large
    end

    test "an endpoint the version does not carry has no instances and no rules" do
      assert {:ok, _} = Governance.persist_binding_set(@org, fleet("fleet", 1, 4))

      assert {:ok, %{capability_instances: [], rules: []}} =
               Governance.fetch_binding_set_for_endpoint(
                 @org,
                 @mission,
                 "fleet",
                 1,
                 "no-such-endpoint"
               )
    end

    test "reads a rows-form version the same way" do
      assert :ok = persist_as_rows(fleet("old", 1, 3))
      {:ok, full} = Governance.fetch_binding_set(@org, @mission, "old", 1)
      endpoint = BindingFleet.endpoint(2)

      assert {:ok, set} =
               Governance.fetch_binding_set_for_endpoint(@org, @mission, "old", 1, endpoint)

      assert {set.capability_instances, set.rules} == slice(full, endpoint)
    end

    test "is refused when a member was added after the version was written, and not found" do
      assert {:ok, _} = Governance.persist_binding_set(@org, fleet("fleet", 1, 6))
      endpoint = BindingFleet.endpoint(1)

      assert {:error, :binding_set_not_found} =
               Governance.fetch_binding_set_for_endpoint(@org, @mission, "nothing", 1, endpoint)

      row = Repo.get_by!(Governance.BindingSetRow, mission_id: @mission, binding_set_id: "fleet")

      %{rows: [[sha]]} =
        Repo.query!("SELECT artifact_sha256 FROM fleet.governed_binding_set_members LIMIT 1")

      Repo.insert_all(
        "governed_binding_set_members",
        [
          %{
            binding_set_row_id: row.id,
            organization_id: @org,
            mission_id: @mission,
            artifact_sha256: sha,
            source_endpoint_ref: BindingFleet.endpoint(11),
            inserted_at: DateTime.utc_now()
          }
        ],
        prefix: "fleet"
      )

      assert {:error, :binding_set_members_mismatch} =
               Governance.fetch_binding_set_for_endpoint(@org, @mission, "fleet", 1, endpoint)
    end
  end

  describe "the active configuration" do
    setup do
      assert {:ok, _} = Governance.persist_binding_set(@org, fleet("fleet", 1, 20))

      # An activation of the stored set that carries no fleet snapshot. Its entries are empty
      # whatever the set holds, so a read of them has no reason to read the set.
      {:ok, read} = Governance.fetch_binding_set(@org, @mission, "fleet", 1)

      assert {:ok, activation} =
               ActivationGenerations.record_binding_set_activation(
                 @org,
                 @mission,
                 "fleet",
                 1,
                 binding_set_content_sha256: BindingSet.content_sha256(read),
                 publish: false
               )

      %{mission: %{organization_id: @org, mission_id: @mission}, activation: activation}
    end

    test "Active.load/1 and the switches read no binding set, and hash nothing", %{
      mission: mission
    } do
      {loaded, work} = traced(fn -> Active.load(mission) end)
      assert {:ok, %{activation: %{}, entries: %{}} = active} = loaded
      refute Map.has_key?(active, :binding_set)
      assert work == %{expanded_members: 0, loads: 0, hashes: 0}

      {switches, work} = traced(fn -> SpacecraftSwitches.running(mission, "sc-1") end)
      assert %{commanding_enabled: nil, telemetry_enabled: nil} = switches
      assert work == %{expanded_members: 0, loads: 0, hashes: 0}
    end

    test "Active.binding_set/2 is the full read, held to its hash", %{
      mission: mission,
      activation: activation
    } do
      {{:ok, set}, work} = traced(fn -> Active.binding_set(mission, activation) end)

      assert %BindingSet{binding_set_id: "fleet", version: 1} = set
      assert work.hashes == 1
      assert work.loads == 1
      assert {:ok, nil} = Active.binding_set(mission, nil)
    end
  end

  defp packets(id), do: Governance.fetch_binding_set_packets(@org, @mission, id, 1)

  defp fleet(id, version, craft, opts \\ []),
    do: BindingFleet.build(@org, @mission, id, version, craft, opts)

  defp distinct_packets(%BindingSet{capability_instances: instances}) do
    instances
    |> Enum.map(& &1.runtime_configuration)
    |> Enum.uniq_by(&{&1.packet_definition_id, &1.version})
    |> Enum.sort_by(&{&1.packet_definition_id, &1.version})
  end

  # Today's write path for the rows form: the same rows a version stored before #447 has.
  defp persist_as_rows(%BindingSet{} = binding_set) do
    packets =
      binding_set.capability_instances |> Enum.map(& &1.runtime_configuration) |> Enum.uniq()

    {:ok, :ok} =
      Repo.transaction(fn ->
        {:ok, _} = PacketDefinitions.persist_all(Repo, packets)
        {:ok, row} = GovernancePersistence.persist_binding_set(Repo, binding_set)

        {:ok, _} =
          GovernancePersistence.persist_capability_instances(
            Repo,
            row,
            binding_set.capability_instances
          )

        {:ok, _} =
          GovernancePersistence.persist_binding_rules(
            Repo,
            row,
            binding_set.rules,
            binding_set.capability_instances
          )

        :ok
      end)

    :ok
  end

  # What `fun` did, counted in calls and not in time, in this process: members passed to
  # `BindingSetStorage.expand/2`, full expansions (`BindingSetStorage.load/1`) and
  # `BindingSet.content_sha256/1` calls. A process cannot be its own tracer, so a collector
  # process receives the trace messages.
  @traced [
    {BindingSetStorage, :expand, 2},
    {BindingSetStorage, :load, 1},
    {BindingSet, :content_sha256, 1}
  ]

  defp traced(fun) do
    test = self()
    collector = spawn_link(fn -> collect(test, %{expanded_members: 0, loads: 0, hashes: 0}) end)

    Enum.each(@traced, &:erlang.trace_pattern(&1, true, [:local]))
    :erlang.trace(self(), true, [:call, {:tracer, collector}])

    result = fun.()

    :erlang.trace(self(), false, [:call])
    Enum.each(@traced, &:erlang.trace_pattern(&1, false, [:local]))
    send(collector, :done)

    receive do
      {:work, work} -> {result, work}
    end
  end

  defp collect(test, work) do
    receive do
      {:trace, _pid, :call, {BindingSetStorage, :expand, [_templates, members]}} ->
        collect(test, %{work | expanded_members: work.expanded_members + length(members)})

      {:trace, _pid, :call, {BindingSetStorage, :load, [_row]}} ->
        collect(test, %{work | loads: work.loads + 1})

      {:trace, _pid, :call, {BindingSet, :content_sha256, [_set]}} ->
        collect(test, %{work | hashes: work.hashes + 1})

      :done ->
        send(test, {:work, work})
    end
  end
end
