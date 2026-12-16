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

  @files [
    a: "Cadence.Control.Alpha",
    b: "Cadence.Management.Beta",
    c: "Cadence.Data.Gamma",
    d: "Cadence.Reads.Delta"
  ]

  defp full_map(overrides \\ %{}) do
    Map.merge(
      %{
        "Control.Alpha" => {:contacts, :orchestration},
        "Management.Beta" => {:contacts, :authoring},
        "Data.Gamma" => {:contacts, :runtime},
        "Reads.Delta" => {:contacts, :read}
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
      |> Map.delete("Reads.Delta")
      |> Map.put("Control.Gone", {:fleet, :orchestration})

    result = run(map, [])

    assert [
             %{message: "area map entry Control.Gone" <> _},
             %{message: "unmapped feature Reads.Delta" <> _}
           ] = result.unmapped

    assert length(Areas.blocking(result, false)) == 2
  end

  test "an invalid entry is unmapped" do
    result = run(full_map(%{"Control.Alpha" => {:nowhere, :orchestration}}), [])
    assert [%{message: "area map entry \"Control.Alpha\"" <> _}] = result.unmapped
  end

  test "a reference inside one area is no area edge" do
    result = run(full_map(), a: :b, a: :c)
    assert result.area_edge == []
  end

  test "an edge the matrix does not allow is one finding per feature pair, weighted" do
    files = @files ++ [e: "Cadence.Control.Epsilon"]

    map =
      full_map(%{
        "Control.Epsilon" => {:contacts, :orchestration},
        "Management.Beta" => {:commanding, :authoring}
      })

    # contacts may not depend on commanding; two files of Control.Alpha / Epsilon reference Beta
    result = run(map, [a: :b, e: :b], files)

    assert [
             %{source: "Control.Alpha", sink: "Management.Beta", weight: 1, message: m1},
             %{source: "Control.Epsilon", sink: "Management.Beta", weight: 1}
           ] = Enum.sort_by(result.area_edge, & &1.source)

    assert m1 =~ "area edge: Control.Alpha (contacts) -> Management.Beta (commanding)"

    assert m1 =~
             "contacts may depend on platform, fleet, ground_network, data_connections, mission_runtime"

    assert m1 =~ "fix:"
  end

  test "an allowed edge and any edge into platform are not findings" do
    map =
      full_map(%{
        "Management.Beta" => {:fleet, :authoring},
        "Data.Gamma" => {:platform, :runtime}
      })

    assert run(map, a: :b, a: :c).area_edge == []
  end

  test "platform may depend on nothing" do
    map = full_map(%{"Control.Alpha" => {:platform, :platform}})
    assert [%{source: "Control.Alpha"}] = run(map, a: :b).area_edge
  end

  test "attention is reachable through its top module and Contracts only" do
    files = [
      a: "Cadence.Control.Alpha",
      t: "Cadence.Reads.Triage",
      i: "Cadence.Reads.Triage.Internal",
      k: "Cadence.Reads.Triage.Contracts.Source"
    ]

    map = %{"Control.Alpha" => {:fleet, :orchestration}, "Reads.Triage" => {:attention, :read}}
    assert run(map, [a: :t, a: :k], files).area_edge == []
    assert [%{sink: "Reads.Triage"}] = run(map, [a: :i], files).area_edge
  end

  test "a runtime plug-in may reference mission_runtime, nothing else may" do
    files = [
      p: "Cadence.Data.Limits.Runtime.Sink",
      q: "Cadence.Data.Limits",
      m: "Cadence.MissionRuntime.Engine"
    ]

    map = %{
      "Data.Limits" => {:attention, :runtime},
      "MissionRuntime.Engine" => {:mission_runtime, :runtime}
    }

    assert run(map, [p: :m], files).area_edge == []
    assert [%{source: "Data.Limits"}] = run(map, [q: :m], files).area_edge
  end

  test "role rules: authoring must not reference runtime" do
    result = run(full_map(), b: :c)
    assert [%{message: "role edge: authoring must not reference runtime" <> _}] = result.role_edge
  end

  test "role rules: runtime reaches only mission_runtime, platform, Contracts and its own runtime" do
    files = [
      c: "Cadence.Data.Gamma",
      b: "Cadence.Management.Beta",
      k: "Cadence.Management.Beta.Contracts.Order",
      r: "Cadence.Data.Other"
    ]

    map = %{
      "Data.Gamma" => {:contacts, :runtime},
      "Management.Beta" => {:contacts, :authoring},
      "Data.Other" => {:contacts, :runtime}
    }

    assert [%{message: "role edge: runtime may reference only" <> _}] =
             run(map, [c: :b], files).role_edge

    assert run(map, [c: :k], files).role_edge == []
    assert run(map, [c: :r], files).role_edge == []
  end

  test "role rules: a read feature is referenced only by read features" do
    assert [%{message: "role edge: a read feature must not be referenced" <> _}] =
             run(full_map(), a: :d).role_edge

    assert run(full_map(), d: :a).role_edge == []
  end

  test "an area cycle is a strongly connected component of more than one area" do
    map =
      full_map(%{"Management.Beta" => {:fleet, :authoring}, "Data.Gamma" => {:models, :runtime}})

    assert run(map, a: :b).area_cycle == []

    # contacts -> fleet -> contacts
    cyclic = run(map, a: :b, b: :a)
    assert [%{message: "area cycle: contacts, fleet" <> _}] = cyclic.area_cycle

    three = run(map, a: :b, b: :c, c: :a)
    assert [%{message: "area cycle: contacts, fleet, models" <> _}] = three.area_cycle
  end

  test "the fleet directory is the sanctioned cross-area read: no area edge, no cycle" do
    files = [
      a: "Cadence.Control.Alpha",
      b: "Cadence.Management.FleetDirectory",
      c: "Cadence.Management.FleetDirectory.Contracts.SpacecraftRef",
      d: "Cadence.Management.Delta"
    ]

    map = %{
      "Control.Alpha" => {:models, :orchestration},
      "Management.FleetDirectory" => {:fleet, :authoring},
      "Management.Delta" => {:fleet, :authoring}
    }

    # models may not depend on fleet, but the directory is open to every area
    assert run(map, [a: :b, a: :c], files).area_edge == []

    # fleet -> models is allowed and models -> directory does not close a cycle; models -> delta does
    assert run(Map.put(map, "Management.Delta", {:models, :authoring}), [a: :b, b: :a], files).area_cycle ==
             []

    assert [%{message: "area edge: Control.Alpha (models) -> Management.Delta" <> _}] =
             run(map, [a: :d], files).area_edge
  end

  test "the summary line carries the counts and strict makes the informational kinds block" do
    result = run(full_map(), b: :c)
    assert Areas.summary(result) =~ "0 cross-area edges, 1 role edges, 0 cycles, 0 unmapped"
    assert Areas.blocking(result, false) == []
    assert [%{kind: :role_edge}] = Areas.blocking(result, true)
  end

  describe "X0 transition" do
    test "a target on an entry does not change its area or role" do
      map = full_map(%{"Control.Alpha" => {:contacts, :orchestration, "Contacts.Alpha"}})
      assert run(map, a: :b).area_edge == []
      assert run(map, []).unmapped == []
    end

    test "the amended matrix: commanding may depend on telemetry, contacts on data_connections" do
      map =
        full_map(%{
          "Control.Alpha" => {:commanding, :orchestration},
          "Management.Beta" => {:telemetry, :authoring}
        })

      assert run(map, a: :b).area_edge == []
      assert [%{source: "Management.Beta"}] = run(map, b: :a).area_edge

      map =
        full_map(%{
          "Control.Alpha" => {:contacts, :orchestration},
          "Management.Beta" => {:data_connections, :authoring}
        })

      assert run(map, a: :b).area_edge == []
      assert [%{source: "Management.Beta"}] = run(map, b: :a).area_edge
    end

    test "the wiring pseudo-area depends on everything and is depended on by everything, in no cycle" do
      map =
        full_map(%{
          "Control.Alpha" => {:wiring, :orchestration, :dissolve},
          "Management.Beta" => {:fleet, :authoring},
          "Data.Gamma" => {:models, :runtime}
        })

      result = run(map, a: :b, a: :c, b: :a, c: :a)
      assert result.area_edge == []
      assert result.area_cycle == []
      assert result.role_edge == []
    end

    test "the directory is also `Cadence.Fleet.Directory`" do
      files = [a: "Cadence.Control.Alpha", d: "Cadence.Fleet.Directory"]
      map = %{"Control.Alpha" => {:models, :orchestration}, "Fleet.Directory" => {:fleet, :read}}
      assert run(map, [a: :d], files).area_edge == []
    end

    test "the ratchet makes the findings of a strict source area blocking, others stay information" do
      result = run(full_map(), b: :c, a: :d)
      assert [_, _] = result.role_edge

      assert Areas.blocking(result, false) == []
      assert [%{kind: :role_edge}] = Areas.blocking(result, false, [:contacts]) |> Enum.take(1)
      assert length(Areas.blocking(result, false, [:contacts])) == 2
      assert Areas.blocking(result, false, [:fleet]) == []
    end

    test "the ratchet covers area edges by their source area and cycles by any member area" do
      map =
        full_map(%{
          "Management.Beta" => {:fleet, :authoring},
          "Data.Gamma" => {:models, :runtime}
        })

      cyclic = run(map, a: :b, b: :a)
      assert [%{kind: :area_edge, source_area: :fleet}] = cyclic.area_edge

      assert Areas.blocking(cyclic, false, [:fleet]) |> Enum.map(& &1.kind) |> Enum.sort() ==
               [:area_cycle, :area_edge]

      assert [%{kind: :area_cycle}] = Areas.blocking(cyclic, false, [:contacts])
      assert Areas.blocking(cyclic, false, [:telemetry]) == []
    end

    test "the pending line counts targets and wiring features" do
      map = %{
        "Control.A" => {:fleet, :orchestration, "Fleet.A"},
        "Fleet.B" => {:fleet, :authoring},
        "Control.Supervisor" => {:wiring, :orchestration, :dissolve}
      }

      assert Areas.pending_summary(map) ==
               "Architecture area targets: 2 features pending their target, 1 wiring features pending W1."
    end
  end
end
