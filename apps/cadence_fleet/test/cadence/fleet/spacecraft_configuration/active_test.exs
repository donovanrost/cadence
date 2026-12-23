defmodule Cadence.Fleet.SpacecraftConfiguration.ActiveTest do
  @moduledoc """
  QA-2101: a read about one spacecraft asks the active generation for that spacecraft's entry
  (`Active.load_for/2`), and gets the entry `Active.load/1` has for it. `Active.load/1` and
  `Active.binding_set/2` stay what the builders read (DEC-R2-1).
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Fleet.ActivationGenerations.ActiveBindingSetRow
  alias Cadence.Fleet.ActivationGenerations.BindingSetActivationRow
  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.Snapshot
  alias Cadence.Fleet.Spacecraft.Contracts.ConfigurationInput
  alias Cadence.Fleet.SpacecraftConfiguration
  alias Cadence.Fleet.SpacecraftConfiguration.Active
  alias Cadence.Fleet.SpacecraftSwitches
  alias Cadence.TestSupport.BindingFleet

  setup do
    %{organization_id: org, mission_id: mission_id} = configuration_mission("active-reads")
    BindingFleet.persist_endpoints!(org, mission_id, 3)
    set = BindingFleet.build(org, mission_id, "set", 1, 3, [])
    assert {:ok, _} = Governance.persist_binding_set(org, set)
    {:ok, read} = Governance.fetch_binding_set(org, mission_id, "set", 1)

    {:ok, fleet} = Snapshot.store(mission_id, entries(25))

    # The activation is inserted as it is stored: admission (approval, the lock order) is not
    # what these reads are about.
    activation =
      %{
        organization_id: org,
        mission_id: mission_id,
        binding_set_id: "set",
        binding_set_version: 1,
        binding_set_content_sha256: BindingSet.content_sha256(read),
        activated_at: DateTime.utc_now(),
        generation: 1,
        metadata: Snapshot.metadata(fleet, %{})
      }
      |> BindingSetActivation.new()
      |> tap(&(&1 |> BindingSetActivationRow.changeset() |> Repo.insert!()))
      |> tap(&(&1 |> ActiveBindingSetRow.changeset() |> Repo.insert!()))

    %{mission: %{organization_id: org, mission_id: mission_id}, activation: activation}
  end

  test "load_for/2 returns the entries of the spacecraft asked for, as load/1 has them", c do
    assert {:ok, %{entries: all, activation: activation}} = Active.load(c.mission)
    assert map_size(all) == 25

    assert {:ok, %{entries: one, activation: ^activation}} = Active.load_for(c.mission, ["sc-7"])
    assert one == %{"sc-7" => all["sc-7"]}

    assert {:ok, %{entries: two}} = Active.load_for(c.mission, ["sc-2", "sc-3", "sc-nope"])
    assert two == Map.take(all, ["sc-2", "sc-3"])

    assert {:ok, %{entries: entries}} = Active.load_for(c.mission, [])
    assert entries == %{}
  end

  test "the per-spacecraft read is one statement over the fleet's members", c do
    sql = statements(fn -> Active.load_for(c.mission, ["sc-7"]) end)
    fleet = Enum.filter(sql, &(&1 =~ "spacecraft_id" and &1 =~ "fleet_members"))
    assert length(fleet) == 1, inspect(sql)
  end

  test "the switches read one spacecraft's entry", c do
    assert %{commanding_enabled: true} = SpacecraftSwitches.running(c.mission, "sc-1")
    assert %{commanding_enabled: false} = SpacecraftSwitches.running(c.mission, "sc-2")
    assert %{commanding_enabled: nil} = SpacecraftSwitches.running(c.mission, "sc-nope")

    assert {:ok, %{entries: %{"sc-1" => %{}}}} =
             SpacecraftConfiguration.active_configuration(c.mission, ["sc-1"])
  end

  test "the full, hash-verified read is unchanged: load/1 reads no set, binding_set/2 does", c do
    {:ok, %{activation: activation} = active} = Active.load(c.mission)
    refute Map.has_key?(active, :binding_set)

    assert {:ok, %BindingSet{binding_set_id: "set", version: 1}} =
             Active.binding_set(c.mission, activation)

    assert {:ok, nil} = Active.binding_set(c.mission, nil)
  end

  defp statements(fun) do
    parent = self()
    handler = {__MODULE__, make_ref()}

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, %{query: query}, _config -> send(parent, {:sql, query}) end,
      nil
    )

    fun.()
    :telemetry.detach(handler)
    drain([])
  end

  defp drain(acc) do
    receive do
      {:sql, query} -> drain([query | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp entries(count) do
    Map.new(1..count, fn n ->
      commanding = rem(n, 2) == 1

      document =
        Map.merge(ConfigurationInput.empty(), %{
          "catalog_revision_id" => "cat-#{n}",
          "commanding_enabled" => commanding
        })

      {"sc-#{n}",
       %{
         "configuration_revision_id" => "rev-#{n}",
         "configuration_version" => 1,
         "catalog_revision_id" => "cat-#{n}",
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
