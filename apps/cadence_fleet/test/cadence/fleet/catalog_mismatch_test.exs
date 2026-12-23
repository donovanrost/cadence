defmodule Cadence.Fleet.CatalogMismatchTest do
  @moduledoc """
  QA-4201: the catalog convergence check and the telemetry-without-endpoint check of Readiness
  are one statement each over the saved heads, and they answer what the old code did by loading
  every configured spacecraft, its pin and its overrides. The oracle here is that algorithm.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.CatalogAuthority
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.Overrides
  alias Cadence.Fleet.SpacecraftAssignments
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Effective
  alias Cadence.Fleet.SpacecraftTypes.SpacecraftTypeStore
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Organizations.Contracts.Organization

  setup do
    {:ok, org} =
      Organizations.persist_organization(
        Organization.new(%{
          display_name: "Acme",
          slug: "acme-#{System.unique_integer([:positive])}"
        })
      )

    {:ok, mission} =
      Missions.persist_mission(
        Mission.new(%{
          organization_id: org.organization_id,
          slug: "m-#{System.unique_integer([:positive])}",
          display_name: "Mission One"
        })
      )

    %{org: org.organization_id, mission: mission}
  end

  defp profile(c, name, catalog) do
    {:ok, profile} =
      SpacecraftTypeStore.persist_spacecraft_type(
        c.org,
        SpacecraftType.new(%{
          mission_id: c.mission.mission_id,
          display_name: name,
          downlink_protocol: :tm,
          uplink_protocol: :tc,
          packet_protocol: :space_packet,
          frame_parameters: %{"frame_size" => 1024},
          applications: %{"telemetry_decom" => %{}},
          catalog_revision_id: catalog
        })
      )

    profile
  end

  defp craft(c, name, profile) do
    {:ok, craft} =
      SpacecraftStore.persist_spacecraft(
        c.org,
        Spacecraft.new(%{
          mission_id: c.mission.mission_id,
          display_name: name,
          spacecraft_type_id: profile && profile.spacecraft_type_id,
          spacecraft_type_version: profile && profile.version
        })
      )

    craft
  end

  defp saved(c, craft, document) do
    row = SpacecraftAssignments.new(c.mission, craft.spacecraft_id, 1, document, "test", %{})
    SpacecraftAssignments.append([%{row | application_basis: "basis"}])
  end

  defp override(c, craft, value) do
    {:ok, _} =
      Overrides.put(
        c.org,
        c.mission.mission_id,
        craft.spacecraft_id,
        "catalog_revision_id",
        value
      )
  end

  # What `CatalogAuthority.mismatches/2` did before: every configured craft, its pin, overrides.
  defp old_mismatches(c) do
    org = c.org
    mission = c.mission.mission_id

    configured =
      org
      |> SpacecraftAssignments.catalog_usage_entries(mission)
      |> Map.new(&{&1.spacecraft_id, &1.catalog_revision_id})

    ids = Map.keys(configured)
    {:ok, spacecraft} = SpacecraftStore.fetch_spacecrafts(org, mission, ids)
    overrides = Overrides.list(org, mission, ids)
    profiles = CatalogAuthority.profiles(org, mission, Map.values(spacecraft))

    for {id, sc} <- spacecraft,
        profile = profiles[{sc.spacecraft_type_id, sc.spacecraft_type_version}],
        profile != nil,
        effective = Effective.resolve(profile, Map.get(overrides, id, %{}))["catalog_revision_id"],
        effective != nil and effective != configured[id] do
      %{
        spacecraft_id: id,
        effective_catalog_revision_id: effective,
        configured_catalog_revision_id: configured[id]
      }
    end
    |> Enum.sort_by(& &1.spacecraft_id)
  end

  test "mismatches equal the old per-craft algorithm", c do
    on_a = profile(c, "On A", "rev-a")
    on_b = profile(c, "On B", "rev-b")
    unset = profile(c, "Unset", nil)

    same = craft(c, "same", on_a)
    moved = craft(c, "moved", on_a)
    overridden = craft(c, "overridden", on_a)
    back = craft(c, "overridden back", on_b)
    unset_craft = craft(c, "unset profile", unset)
    loose = craft(c, "no profile", nil)
    unconfigured = craft(c, "unconfigured", on_a)

    saved(c, same, %{"catalog_revision_id" => "rev-a"})
    saved(c, moved, %{"catalog_revision_id" => "rev-old"})
    saved(c, overridden, %{"catalog_revision_id" => "rev-a"})
    saved(c, back, %{"catalog_revision_id" => "rev-b"})
    saved(c, unset_craft, %{"catalog_revision_id" => "rev-x"})
    saved(c, loose, %{"catalog_revision_id" => "rev-x"})
    override(c, overridden, "rev-own")
    override(c, back, "rev-b")

    expected = old_mismatches(c)

    assert Enum.map(expected, & &1.spacecraft_id) ==
             Enum.sort([moved.spacecraft_id, overridden.spacecraft_id])

    refute unconfigured.spacecraft_id in Enum.map(expected, & &1.spacecraft_id)
    assert CatalogAuthority.mismatches(c.org, c.mission.mission_id) == expected
  end

  test "telemetry on without a managed endpoint names only the craft that lack one", c do
    on = craft(c, "on", nil)
    on_with_endpoint = craft(c, "on with endpoint", nil)
    off = craft(c, "off", nil)
    no_catalog = craft(c, "no catalog", nil)

    for craft <- [on, on_with_endpoint] do
      saved(c, craft, %{"catalog_revision_id" => "rev-a", "telemetry_enabled" => true})
    end

    saved(c, off, %{"catalog_revision_id" => "rev-a", "telemetry_enabled" => false})
    saved(c, no_catalog, %{"telemetry_enabled" => true})

    {:ok, _} =
      SourceEndpoints.ensure_managed_source_endpoint(c.org, on_with_endpoint)

    {:ok, _} = SourceEndpoints.ensure_managed_source_endpoint(c.org, off)

    assert SpacecraftAssignments.telemetry_without_managed_endpoint(c.org, c.mission.mission_id) ==
             [on.spacecraft_id]
  end

  test "name samples name each key's first craft by name, as name_sample did per key", c do
    craft = for name <- ~w(delta alpha charlie bravo echo), do: craft(c, name, nil)
    ids = Enum.map(craft, & &1.spacecraft_id)
    mission = c.mission.mission_id

    by_key = %{a: ids, b: Enum.take(ids, 2), c: [], d: ["not-a-craft"]}
    samples = Spacecraft.name_samples(c.org, mission, by_key, 3)

    assert Map.keys(samples) |> Enum.sort() == [:a, :b]

    for {key, key_ids} <- [a: ids, b: Enum.take(ids, 2)] do
      assert samples[key] == Spacecraft.name_sample(c.org, mission, key_ids, 3)
    end

    assert Enum.map(samples.a, & &1["name"]) == ~w(alpha bravo charlie)
  end
end
