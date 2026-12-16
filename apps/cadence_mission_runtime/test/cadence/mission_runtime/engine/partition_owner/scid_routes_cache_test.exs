defmodule Cadence.MissionRuntime.Engine.PartitionOwner.ScidRoutesCacheTest do
  @moduledoc """
  A craft's SCID is edited through the spacecraft API with no activation, and a relay's set through
  a reviewed change, so a partition's routes are pushed by control (a `ScidRoutesBasis`) and only
  held here: read from the mission when the partition starts, replaced by a newer basis, and a
  refusal is told to control at most every few seconds (never on every batch).
  """
  use ExUnit.Case, async: false

  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.MissionAdmission
  alias Cadence.MissionRuntime.Engine.PartitionOwner.ScidRoutesCache
  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis

  @key PartitionKey.new(%{affinity: :source_endpoint, value: "endpoint-1"})
  @activation %{organization_id: "org", mission_id: "mission"}

  defp basis(scid, origins \\ [], issued_at \\ DateTime.utc_now(), endpoint \\ "endpoint-1") do
    {:ok, basis} =
      ScidRoutesBasis.new("org", "mission", issued_at, %{
        endpoint => ScidRoutes.new(endpoint, "sc", scid, origins)
      })

    basis
  end

  defp refused(frames \\ 1), do: %{scid_check: %{refused: %{99 => frames}}}

  describe "a partition that starts" do
    setup do
      namespace = ProcessNamespace.default()
      mission = "mission-cache-#{System.unique_integer([:positive])}"

      {:ok, admission} =
        MissionAdmission.start_link(process_namespace: namespace, mission_id: mission)

      on_exit(fn -> if Process.alive?(admission), do: GenServer.stop(admission) end)
      %{admission: admission}
    end

    test "reads the routes of its endpoint the mission holds, locally", %{admission: admission} do
      :newer =
        MissionAdmission.put_scid_routes(admission, basis(7, [{"sc-a", 21, :active, "e-a"}]))

      routes = @activation |> ScidRoutesCache.build(@key, admission) |> ScidRoutesCache.routes()

      assert routes.own_scid == 7
      assert ScidRoutes.classify(routes, 21) == {:relayed, "sc-a"}
      assert ScidRoutes.classify(routes, 11) == :mismatch
    end

    test "checks nothing when no basis, or none naming its endpoint, was pushed", %{
      admission: admission
    } do
      refute admission |> then(&ScidRoutesCache.build(@activation, @key, &1)) |> checks?()

      :newer =
        MissionAdmission.put_scid_routes(admission, basis(7, [], DateTime.utc_now(), "other"))

      refute admission |> then(&ScidRoutesCache.build(@activation, @key, &1)) |> checks?()
    end

    test "keeps the newest basis, and an equal one changes nothing", %{admission: admission} do
      now = DateTime.utc_now()
      assert :newer = MissionAdmission.put_scid_routes(admission, basis(7, [], now))

      assert :unchanged =
               MissionAdmission.put_scid_routes(admission, basis(7, [], DateTime.add(now, 5)))

      assert :older =
               MissionAdmission.put_scid_routes(admission, basis(9, [], DateTime.add(now, -5)))

      assert :newer =
               MissionAdmission.put_scid_routes(admission, basis(11, [], DateTime.add(now, 5)))

      assert MissionAdmission.scid_routes(admission, "endpoint-1").own_scid == 11
    end
  end

  test "a source that is not an endpoint partition, or an admission that is gone, checks nothing" do
    other = PartitionKey.new(%{affinity: :mission, value: "mission"})
    refute @activation |> ScidRoutesCache.build(other, nil) |> checks?()
    refute @activation |> ScidRoutesCache.build(@key, nil) |> checks?()

    {pid, ref} = spawn_monitor(fn -> :ok end)
    assert_receive {:DOWN, ^ref, _, _, _}
    refute @activation |> ScidRoutesCache.build(@key, pid) |> checks?()
  end

  test "a pushed basis replaces the routes, so an edited SCID decodes" do
    cache = ScidRoutesCache.build(@activation, @key, nil)
    cache = ScidRoutesCache.apply_basis(cache, basis(7), @key)
    assert ScidRoutes.classify(ScidRoutesCache.routes(cache), 11) == :mismatch

    cache = ScidRoutesCache.note_refusals(cache, refused())
    assert cache.refused?

    cache = ScidRoutesCache.apply_basis(cache, basis(11), @key)
    refute cache.refused?
    assert ScidRoutes.classify(ScidRoutesCache.routes(cache), 11) == :direct
  end

  test "a relay's pushed set takes effect" do
    cache = ScidRoutesCache.build(@activation, @key, nil)
    cache = ScidRoutesCache.apply_basis(cache, basis(11, [{"sc-a", 21, :active, "e-a"}]), @key)
    assert ScidRoutes.classify(ScidRoutesCache.routes(cache), 22) == :mismatch

    origins = [{"sc-a", 21, :active, "e-a"}, {"sc-b", 22, :active, "e-b"}]
    cache = ScidRoutesCache.apply_basis(cache, basis(11, origins), @key)

    assert ScidRoutes.classify(ScidRoutesCache.routes(cache), 22) == {:relayed, "sc-b"}
  end

  test "a refusal is told to control once, then again only after the retry interval" do
    cache = ScidRoutesCache.build(@activation, @key, nil)
    assert {:none, ^cache} = ScidRoutesCache.take_refusal(cache)

    {:notify, told} =
      cache |> ScidRoutesCache.note_refusals(refused()) |> ScidRoutesCache.take_refusal()

    # A foreign stream keeps being refused: no second observation inside the interval.
    again = ScidRoutesCache.note_refusals(told, refused())
    assert {:none, ^again} = ScidRoutesCache.take_refusal(again)

    # After the interval it is told again.
    later = %{again | notified_at: again.notified_at - 5_000}
    assert {:notify, _cache} = ScidRoutesCache.take_refusal(later)
  end

  test "a batch that refused nothing leaves the cache as it was" do
    cache = ScidRoutesCache.build(@activation, @key, nil)

    assert ScidRoutesCache.note_refusals(cache, %{scid_check: %{refused: %{}}}) == cache
    assert ScidRoutesCache.note_refusals(cache, %{scid_check: nil}) == cache
    assert ScidRoutesCache.note_refusals(cache, %{}) == cache
  end

  defp checks?(cache), do: cache |> ScidRoutesCache.routes() |> ScidRoutes.checks?()
end
