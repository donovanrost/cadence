defmodule Cadence.Platform.Architecture.DependencyBoundaryTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.{Baseline, DependencyBoundary, PlaneMap, Report}

  defp analyze(graph, modules, opts \\ []) do
    DependencyBoundary.analyze(graph, modules, opts)
  end

  defp kinds(analysis), do: analysis.findings |> Enum.map(& &1.kind) |> Enum.sort()

  defp sources(files), do: fn path -> Map.get(files, path) end

  test "direction follows the ADR-025 table" do
    graph = %{
      "lib/a.ex" => %{"lib/b.ex" => "runtime", "lib/c.ex" => "runtime"},
      "lib/b.ex" => %{},
      "lib/c.ex" => %{}
    }

    modules = %{
      "lib/a.ex" => "Cadence.Management.Settings.Thing",
      "lib/b.ex" => "Cadence.Data.Telemetry",
      "lib/c.ex" => "Cadence.Platform.Repo"
    }

    assert [%{kind: :direction, source_module: "Cadence.Management.Settings.Thing"} = finding] =
             analyze(graph, modules).findings

    assert finding.sink_module == "Cadence.Data.Telemetry"
  end

  test "composition is exempt and unclassified modules fail" do
    graph = %{
      "lib/a.ex" => %{"lib/b.ex" => "runtime"},
      "lib/b.ex" => %{"lib/c.ex" => "runtime"},
      "lib/c.ex" => %{}
    }

    modules = %{
      "lib/a.ex" => "Cadence.Application",
      "lib/b.ex" => "Cadence.Data.Telemetry",
      "lib/c.ex" => "Cadence.Mystery.Thing"
    }

    assert kinds(analyze(graph, modules)) == [:unclassified_module]
  end

  test "the surface rule applies to sealed features only" do
    graph = %{
      "lib/w.ex" => %{"lib/q.ex" => "runtime", "lib/top.ex" => "runtime", "lib/c.ex" => "export"}
    }

    modules = %{
      "lib/w.ex" => "CadenceWeb.Thing",
      "lib/q.ex" => "Cadence.Control.Commanding.Queue",
      "lib/top.ex" => "Cadence.Control.Commanding",
      "lib/c.ex" => "Cadence.Control.Commanding.Contracts.Order"
    }

    open = analyze(graph, modules)
    assert open.findings == []
    assert open.unsealed_surface == 1

    sealed = analyze(graph, modules, sealed: MapSet.new(["Control.Commanding"]))
    assert [%{kind: :surface, sink_module: "Cadence.Control.Commanding.Queue"}] = sealed.findings
    assert sealed.unsealed_surface == 0
  end

  test "a schema is internal to its feature, except for Reads" do
    graph = %{
      "lib/same.ex" => %{"lib/row.ex" => "runtime"},
      "lib/other.ex" => %{"lib/row.ex" => "runtime"},
      "lib/reads.ex" => %{"lib/row.ex" => "runtime"},
      "lib/row.ex" => %{}
    }

    modules = %{
      "lib/same.ex" => "Cadence.Control.Contacts.Planner",
      "lib/other.ex" => "Cadence.Control.Providers.Sync",
      "lib/reads.ex" => "Cadence.Reads.Screens.Contacts",
      "lib/row.ex" => "Cadence.Control.Contacts.ContactRow"
    }

    files = %{"lib/row.ex" => "defmodule X do\n  use Ecto.Schema\nend\n"}
    result = analyze(graph, modules, read_source: sources(files))

    assert [%{kind: :schema_internal, source_module: "Cadence.Control.Providers.Sync"}] =
             result.findings
  end

  test "Reads writing a foreign schema is flagged, reading is not" do
    graph = %{
      "lib/w.ex" => %{"lib/row.ex" => "runtime"},
      "lib/r.ex" => %{"lib/row.ex" => "runtime"},
      "lib/row.ex" => %{}
    }

    modules = %{
      "lib/w.ex" => "Cadence.Reads.Writer",
      "lib/r.ex" => "Cadence.Reads.Reader",
      "lib/row.ex" => "Cadence.Control.Contacts.ContactRow"
    }

    files = %{
      "lib/row.ex" => "use Ecto.Schema",
      "lib/w.ex" => """
      defmodule Cadence.Reads.Writer do
        alias Cadence.Control.Contacts.ContactRow
        def go(row), do: Cadence.Platform.Repo.delete(ContactRow.changeset(row))
      end
      """,
      "lib/r.ex" => """
      defmodule Cadence.Reads.Reader do
        alias Cadence.Control.Contacts.ContactRow
        def go, do: Cadence.Platform.Repo.all(ContactRow)
      end
      """
    }

    assert [%{kind: :reads_write, source_module: "Cadence.Reads.Writer"}] =
             analyze(graph, modules, read_source: sources(files)).findings
  end

  test "legacy context checks still apply between unmoved files" do
    graph = %{
      "lib/cadence/telemetry/a.ex" => %{
        "lib/cadence/contacts/contact_store/contact_row.ex" => "runtime"
      },
      "lib/cadence/contacts/contact_store/contact_row.ex" => %{}
    }

    modules = %{
      "lib/cadence/telemetry/a.ex" => "Cadence.Telemetry.A",
      "lib/cadence/contacts/contact_store/contact_row.ex" =>
        "Cadence.Contacts.ContactStore.ContactRow"
    }

    map =
      PlaneMap.parse("""
      x\tCadence.Telemetry.A\tdata\tdata\tD1
      y\tCadence.Contacts.ContactStore.ContactRow\tcontrol\tcontrol\tC2
      """)

    assert :context_schema in kinds(analyze(graph, modules, plane_map: map))
  end

  test "legacy context checks skip an edge once either end is namespaced" do
    graph = %{
      "lib/cadence/platform/observability/sampler.ex" => %{"lib/cadence/contacts.ex" => "runtime"},
      "lib/cadence/contacts.ex" => %{}
    }

    modules = %{
      "lib/cadence/platform/observability/sampler.ex" => "Cadence.Platform.Observability.Sampler",
      "lib/cadence/contacts.ex" => "Cadence.Contacts"
    }

    map =
      PlaneMap.parse("""
      x\tCadence.Platform.Observability.Sampler\tplatform\tplatform\tPF1
      y\tCadence.Contacts\tcontrol\tcontrol\tC2
      """)

    kinds = kinds(analyze(graph, modules, plane_map: map))
    assert :direction in kinds
    refute :context_direction in kinds
  end

  describe "report" do
    @graph %{"lib/a.ex" => %{"lib/b.ex" => "runtime"}, "lib/b.ex" => %{}}
    @modules %{
      "lib/a.ex" => "Cadence.Management.Settings.Thing",
      "lib/b.ex" => "Cadence.Data.Telemetry"
    }

    defp report(entries) do
      Report.build(analyze(@graph, @modules), entries, %{})
    end

    test "a baselined edge is silent and the gate line shows zeros" do
      entry = %{
        node: "M2",
        kind: :direction,
        source: "Cadence.Management.Settings.Thing",
        sink: "Cadence.Data.Telemetry"
      }

      %{failures: [], lines: [summary, tolerated | _]} = report([entry])

      assert summary =~ "dependency boundaries: 0 new wrong-way edges, 0 stale baseline entries"

      refute Regex.match?(
               ~r/(^|[ ,])[1-9][0-9]* /,
               String.replace(summary, ~r/^.*boundaries:/, "")
             )

      assert tolerated =~ "1 tolerated edges (M2 1)"
    end

    test "a new edge and a stale entry both fail" do
      stale = %{
        node: "M2",
        kind: :direction,
        source: "Cadence.Management.Gone",
        sink: "Cadence.Data.Telemetry"
      }

      %{failures: failures, lines: [summary | _]} = report([stale])

      assert summary =~ "1 new wrong-way edges, 1 stale baseline entries"
      assert Enum.any?(failures, &String.starts_with?(&1, "new: direction"))
      assert Enum.any?(failures, &String.starts_with?(&1, "stale baseline entry"))
    end

    test "an owner that disagrees with MAP is stale" do
      entry = %{
        node: "ZZ",
        kind: :direction,
        source: "Cadence.Management.Settings.Thing",
        sink: "Cadence.Data.Telemetry"
      }

      map = %{"Cadence.Management.Settings.Thing" => %{layer: :management, node: "M2"}}

      %{failures: failures} =
        Report.build(analyze(@graph, @modules, plane_map: map), [entry], map)

      assert Enum.any?(failures, &(&1 =~ "owner is M2"))
    end
  end

  test "the baseline module is the only baselinable surface" do
    assert Baseline.kinds() == [:direction, :surface, :reads_write]
  end
end
