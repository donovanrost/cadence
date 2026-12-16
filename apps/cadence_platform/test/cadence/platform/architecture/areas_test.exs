defmodule Cadence.Platform.Architecture.AreasTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.Areas

  # Each feature is one file `lib/<name>.ex`; `edges` lists "from -> to" pairs of file names.
  defp analyze(files, map, edges) do
    modules = Map.new(files, fn {name, module} -> {"lib/#{name}.ex", module} end)

    graph =
      Enum.reduce(edges, Map.new(modules, fn {path, _} -> {path, %{}} end), fn {from, to}, acc ->
        Map.update!(acc, "lib/#{from}.ex", &Map.put(&1, "lib/#{to}.ex", "runtime"))
      end)

    Areas.analyze(graph, modules, map)
  end

  # Four features of Contacts, one per role.
  @files [
    a: "Cadence.Contacts.Alpha",
    b: "Cadence.Contacts.Beta",
    c: "Cadence.Contacts.Gamma",
    d: "Cadence.Contacts.Delta"
  ]

  defp full_map(overrides \\ %{}) do
    Map.merge(
      %{
        "Contacts.Alpha" => {:contacts, :orchestration},
        "Contacts.Beta" => {:contacts, :authoring},
        "Contacts.Gamma" => {:contacts, :runtime},
        "Contacts.Delta" => {:contacts, :read}
      },
      overrides
    )
  end

  defp run(map, edges, files \\ @files) do
    analyze(Enum.map(files, fn {k, v} -> {Atom.to_string(k), v} end), map, edges_for(edges))
  end

  defp edges_for(edges),
    do: Enum.map(edges, fn {a, b} -> {Atom.to_string(a), Atom.to_string(b)} end)

  test "a feature missing from the map is unmapped, a stale entry too, both blocking" do
    map =
      full_map()
      |> Map.delete("Contacts.Delta")
      |> Map.put("Contacts.Gone", {:contacts, :orchestration})

    result = run(map, [])

    assert [
             %{message: "area map entry Contacts.Gone" <> _},
             %{message: "unmapped feature Contacts.Delta" <> _}
           ] = result.unmapped

    assert length(Areas.blocking(result)) == 2
  end

  test "an invalid entry is unmapped" do
    result = run(full_map(%{"Contacts.Alpha" => {:nowhere, :orchestration}}), [])
    assert [%{message: "area map entry \"Contacts.Alpha\"" <> _}] = result.unmapped
  end

  test "a reference inside one area is no area edge" do
    result = run(full_map(), a: :b, a: :c)
    assert result.area_edge == []
  end

  test "an edge the matrix does not allow is one finding per feature pair, weighted" do
    files = @files ++ [e: "Cadence.Contacts.Epsilon"]

    map =
      full_map(%{
        "Contacts.Epsilon" => {:contacts, :orchestration},
        "Commanding.Beta" => {:commanding, :authoring}
      })

    files = files ++ [f: "Cadence.Commanding.Beta"]

    # contacts may not depend on commanding; two files of Alpha / Epsilon reference Commanding.Beta
    result = run(map, [a: :f, e: :f], files)

    assert [
             %{source: "Contacts.Alpha", sink: "Commanding.Beta", weight: 1, message: m1},
             %{source: "Contacts.Epsilon", sink: "Commanding.Beta", weight: 1}
           ] = Enum.sort_by(result.area_edge, & &1.source)

    assert m1 =~ "area edge: Contacts.Alpha (contacts) -> Commanding.Beta (commanding)"

    assert m1 =~
             "contacts may depend on platform, fleet, ground_network, data_connections, mission_runtime"

    assert m1 =~ "fix:"
  end

  test "an allowed edge and any edge into platform are not findings" do
    files = @files ++ [p: "Cadence.Platform.Thing", f: "Cadence.Fleet.Thing"]

    map =
      full_map(%{"Platform.Thing" => {:platform, :platform}, "Fleet.Thing" => {:fleet, :read}})

    assert run(map, [a: :p, a: :f], files).area_edge == []
  end

  test "platform may depend on nothing" do
    files = [p: "Cadence.Platform.Thing", f: "Cadence.Fleet.Thing"]
    map = %{"Platform.Thing" => {:platform, :platform}, "Fleet.Thing" => {:fleet, :read}}
    assert [%{source: "Platform.Thing"}] = run(map, [p: :f], files).area_edge
  end

  test "attention is reachable through its top module and Contracts only" do
    files = [
      a: "Cadence.Fleet.Alpha",
      t: "Cadence.Attention.Triage",
      i: "Cadence.Attention.Triage.Internal",
      k: "Cadence.Attention.Triage.Contracts.Source"
    ]

    map = %{"Fleet.Alpha" => {:fleet, :orchestration}, "Attention.Triage" => {:attention, :read}}
    assert run(map, [a: :t, a: :k], files).area_edge == []
    assert [%{sink: "Attention.Triage"}] = run(map, [a: :i], files).area_edge
  end

  test "a runtime plug-in may reference mission_runtime, nothing else may" do
    files = [
      p: "Cadence.Telemetry.Limits.Runtime.Sink",
      q: "Cadence.Telemetry.Limits",
      m: "Cadence.MissionRuntime.Engine"
    ]

    map = %{
      "Telemetry.Limits" => {:attention, :runtime},
      "MissionRuntime.Engine" => {:mission_runtime, :runtime}
    }

    # `attention` may not depend on mission_runtime by the matrix; the plug-in may
    assert run(map, [p: :m], files).area_edge == []
    assert [%{source: "Telemetry.Limits"}] = run(map, [q: :m], files).area_edge
  end

  test "role rules: authoring must not reference runtime" do
    result = run(full_map(), b: :c)
    assert [%{message: "role edge: authoring must not reference runtime" <> _}] = result.role_edge
  end

  test "role rules: runtime reaches only mission_runtime, platform, Contracts and its own runtime" do
    files = [
      c: "Cadence.Contacts.Gamma",
      b: "Cadence.Contacts.Beta",
      k: "Cadence.Contacts.Beta.Contracts.Order",
      r: "Cadence.Contacts.Other"
    ]

    map = %{
      "Contacts.Gamma" => {:contacts, :runtime},
      "Contacts.Beta" => {:contacts, :authoring},
      "Contacts.Other" => {:contacts, :runtime}
    }

    assert [%{message: "role edge: runtime may reference only" <> _}] =
             run(map, [c: :b], files).role_edge

    assert run(map, [c: :k], files).role_edge == []
    assert run(map, [c: :r], files).role_edge == []
  end

  test "role rules: a read feature is called by any role of its own area, not of another" do
    # inside one area any role may call a read feature (a statement joins the area's tables)
    assert run(full_map(), a: :d).role_edge == []
    assert run(full_map(), d: :a).role_edge == []

    files = [a: "Cadence.Commanding.Alpha", d: "Cadence.Contacts.Delta"]

    map = %{
      "Commanding.Alpha" => {:commanding, :orchestration},
      "Contacts.Delta" => {:contacts, :read}
    }

    assert [%{message: "role edge: a read feature must not be referenced" <> _}] =
             run(map, [a: :d], files).role_edge

    assert run(map, [d: :a], files).role_edge == []
  end

  test "an area cycle is a strongly connected component of more than one area" do
    files = [
      a: "Cadence.Contacts.Alpha",
      b: "Cadence.Fleet.Beta",
      c: "Cadence.Models.Gamma"
    ]

    map = %{
      "Contacts.Alpha" => {:contacts, :orchestration},
      "Fleet.Beta" => {:fleet, :authoring},
      "Models.Gamma" => {:models, :runtime}
    }

    assert run(map, [a: :b], files).area_cycle == []

    # contacts -> fleet -> contacts
    cyclic = run(map, [a: :b, b: :a], files)
    assert [%{message: "area cycle: contacts, fleet" <> _}] = cyclic.area_cycle

    three = run(map, [a: :b, b: :c, c: :a], files)
    assert [%{message: "area cycle: contacts, fleet, models" <> _}] = three.area_cycle
  end

  test "the fleet directory is the sanctioned cross-area read: no area edge, no cycle" do
    files = [
      a: "Cadence.Models.Alpha",
      b: "Cadence.Fleet.Directory",
      c: "Cadence.Fleet.Directory.Contracts.SpacecraftRef",
      d: "Cadence.Fleet.Delta"
    ]

    map = %{
      "Models.Alpha" => {:models, :orchestration},
      "Fleet.Directory" => {:fleet, :read},
      "Fleet.Delta" => {:fleet, :authoring}
    }

    # models may not depend on fleet, but the directory is open to every area
    assert run(map, [a: :b, a: :c], files).area_edge == []

    # fleet -> models is allowed and models -> directory does not close a cycle
    assert run(map, [b: :a], files).area_cycle == []

    assert [%{message: "area edge: Models.Alpha (models) -> Fleet.Delta" <> _}] =
             run(map, [a: :d], files).area_edge
  end

  test "the amended matrix: commanding may depend on telemetry, contacts on data_connections" do
    files = [a: "Cadence.Commanding.Alpha", b: "Cadence.Telemetry.Beta"]

    map = %{
      "Commanding.Alpha" => {:commanding, :orchestration},
      "Telemetry.Beta" => {:telemetry, :authoring}
    }

    assert run(map, [a: :b], files).area_edge == []
    assert [%{source: "Telemetry.Beta"}] = run(map, [b: :a], files).area_edge

    files = [a: "Cadence.Contacts.Alpha", b: "Cadence.DataConnections.Beta"]

    map = %{
      "Contacts.Alpha" => {:contacts, :orchestration},
      "DataConnections.Beta" => {:data_connections, :authoring}
    }

    assert run(map, [a: :b], files).area_edge == []
    assert [%{source: "DataConnections.Beta"}] = run(map, [b: :a], files).area_edge
  end

  test "every kind but the sibling count blocks, and the summary lines carry the counts" do
    result = run(full_map(), b: :c)
    assert Areas.summary(result) =~ "0 cross-area edges, 1 role edges, 0 cycles, 0 unmapped"
    assert [%{kind: :role_edge}] = Areas.blocking(result)
  end

  describe "sibling-internal references" do
    @sibling_files [
      a: "Cadence.Fleet.Alpha",
      t: "Cadence.Fleet.Beta",
      i: "Cadence.Fleet.Beta.Store",
      k: "Cadence.Fleet.Beta.Contracts.Ref",
      o: "Cadence.Models.Other.Internal",
      m: "Cadence.Models.Other"
    ]

    @sibling_map %{
      "Fleet.Alpha" => {:fleet, :orchestration},
      "Fleet.Beta" => {:fleet, :authoring},
      "Models.Other" => {:models, :authoring}
    }

    test "a sibling's top module and Contracts are the surface; its internals are counted" do
      assert run(@sibling_map, [a: :t, a: :k], @sibling_files).sibling_internal == []

      result = run(@sibling_map, [a: :i], @sibling_files)

      assert [%{source: "Fleet.Alpha", sink: "Fleet.Beta", weight: 1, message: message}] =
               result.sibling_internal

      assert message =~ "sibling internal: Fleet.Alpha -> Fleet.Beta (fleet), 1 file(s)"
      assert message =~ "fix:"
    end

    test "they are listed only on request" do
      result = run(@sibling_map, [a: :i], @sibling_files)
      assert Areas.listed(result, false) == []
      assert [%{kind: :sibling_internal}] = Areas.listed(result, true)
    end

    test "they never block, and other areas' internals are not counted here" do
      result = run(@sibling_map, [a: :i, a: :o], @sibling_files)

      assert Areas.blocking(result) == []
      assert [%{sink: "Fleet.Beta"}] = result.sibling_internal

      assert Areas.sibling_summary(result) ==
               "Architecture sibling-internal references (informational): 1 file edges in 1 feature pairs."
    end
  end
end
