defmodule Cadence.Platform.Architecture.DependencyBoundaryTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.{DependencyBoundary, Report}

  defp analyze(graph, modules, opts \\ []) do
    DependencyBoundary.analyze(graph, modules, opts)
  end

  defp kinds(analysis), do: analysis.findings |> Enum.map(& &1.kind) |> Enum.sort()

  defp sources(files), do: fn path -> Map.get(files, path) end

  @surface_graph %{
    "lib/w.ex" => %{"lib/q.ex" => "runtime", "lib/top.ex" => "runtime", "lib/c.ex" => "export"}
  }
  @surface_modules %{
    "lib/w.ex" => "CadenceWeb.Thing",
    "lib/q.ex" => "Cadence.Control.Commanding.Queue",
    "lib/top.ex" => "Cadence.Control.Commanding",
    "lib/c.ex" => "Cadence.Control.Commanding.Contracts.Order"
  }

  test "an area's read feature is never a sealed sink; any other area feature is" do
    graph = %{"lib/w.ex" => %{"lib/r.ex" => "runtime", "lib/i.ex" => "runtime"}}

    modules = %{
      "lib/w.ex" => "CadenceWeb.Thing",
      "lib/r.ex" => "Cadence.Fleet.SpacecraftViews.Row",
      "lib/i.ex" => "Cadence.Fleet.Spacecraft.Store"
    }

    read = MapSet.new(["Fleet.SpacecraftViews"])

    assert [%{kind: :surface, sink_module: "Cadence.Fleet.Spacecraft.Store"}] =
             analyze(graph, modules, read_features: read).findings

    assert [:surface, :surface] = kinds(analyze(graph, modules))
  end

  test "the Mission runtime's internals are open to runtime-role features and runtime plug-ins only" do
    graph = %{
      "lib/rt.ex" => %{"lib/internal.ex" => "runtime"},
      "lib/plug.ex" => %{"lib/internal.ex" => "runtime"},
      "lib/other.ex" => %{"lib/internal.ex" => "runtime"}
    }

    modules = %{
      "lib/rt.ex" => "Cadence.Data.Telemetry.Storage",
      "lib/plug.ex" => "Cadence.Data.Limits.Runtime.Plugin",
      "lib/other.ex" => "Cadence.Data.Limits.Rules",
      "lib/internal.ex" => "Cadence.MissionRuntime.Engine.PathCoordinator"
    }

    runtime = MapSet.new(["Data.Telemetry"])

    assert [%{kind: :surface, source_module: "Cadence.Data.Limits.Rules"}] =
             analyze(graph, modules, runtime_features: runtime).findings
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

  test "every feature is sealed: an internal sink is a surface edge" do
    assert [%{kind: :surface, sink_module: "Cadence.Control.Commanding.Queue"}] =
             analyze(@surface_graph, @surface_modules).findings
  end

  test "Platform features are sealed too" do
    graph = %{"lib/a.ex" => %{"lib/p.ex" => "runtime"}, "lib/p.ex" => %{}}

    modules = %{
      "lib/a.ex" => "Cadence.Control.Thing",
      "lib/p.ex" => "Cadence.Platform.Secrets.Resolver"
    }

    assert [%{kind: :surface}] = analyze(graph, modules).findings
  end

  test "a Reads feature is never a sink of the surface rule" do
    graph = %{"lib/w.ex" => %{"lib/r.ex" => "runtime"}, "lib/r.ex" => %{}}

    modules = %{
      "lib/w.ex" => "CadenceWeb.Thing",
      "lib/r.ex" => "Cadence.Reads.Dashboards.Sources.Telemetry"
    }

    assert analyze(graph, modules).findings == []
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
      "lib/other.ex" => "Cadence.GroundNetwork.Providers.Sync",
      "lib/reads.ex" => "Cadence.Reads.Screens.Contacts",
      "lib/row.ex" => "Cadence.Control.Contacts.ContactRow"
    }

    files = %{"lib/row.ex" => "defmodule X do\n  use Ecto.Schema\nend\n"}
    result = analyze(graph, modules, read_source: sources(files))

    assert Enum.any?(
             result.findings,
             &(&1.kind == :schema_internal and
                 &1.source_module == "Cadence.GroundNetwork.Providers.Sync")
           )

    refute Enum.any?(result.findings, &(&1.source_module == "Cadence.Reads.Screens.Contacts"))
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

  test "the SQL table check runs through analyze" do
    graph = %{"lib/c.ex" => %{}, "lib/m.ex" => %{}, "lib/row.ex" => %{}}

    modules = %{
      "lib/c.ex" => "Cadence.GroundNetwork.Ephemeris",
      "lib/m.ex" => "Cadence.GroundNetwork.ProviderSetup",
      "lib/row.ex" => "Cadence.GroundNetwork.ProviderSetup.ProviderRow"
    }

    files = %{
      "lib/c.ex" => ~S|defmodule X do
        def q, do: Repo.query!("SELECT 1 FROM ground_network.mission_providers p")
      end|
    }

    result =
      analyze(graph, modules,
        read_source: sources(files),
        table_owners:
          {%{
             "mission_providers" =>
               {"Cadence.GroundNetwork.ProviderSetup.ProviderRow", "ground_network"}
           }, []}
      )

    assert [%{kind: :sql_table, source_module: "Cadence.GroundNetwork.Ephemeris"}] =
             result.findings
  end

  describe "contracts purity" do
    defp contracts_findings(sink_module) do
      graph = %{"lib/c.ex" => %{"lib/t.ex" => "runtime"}, "lib/t.ex" => %{}}

      modules = %{
        "lib/c.ex" => "Cadence.Control.Contacts.Contracts.Window",
        "lib/t.ex" => sink_module
      }

      analyze(graph, modules).findings
    end

    test "a Contracts module may reference Contracts, Platform top modules and libraries" do
      assert contracts_findings("Cadence.Control.Commanding.Contracts.Order") == []
      assert contracts_findings("Cadence.Platform.Accounts") == []
      assert contracts_findings("Cadence.Platform.Accounts.Contracts.ActorRef") == []
    end

    test "a Contracts module referencing a feature internal fails" do
      assert [
               %{
                 kind: :contracts_purity,
                 sink_module: "Cadence.Control.Contacts.Vocabulary"
               }
             ] =
               contracts_findings("Cadence.Control.Contacts.Vocabulary")
    end

    test "a Contracts module referencing a same-layer top module or a Platform internal fails" do
      assert [%{kind: :contracts_purity}] = contracts_findings("Cadence.Control.Commanding")

      assert Enum.any?(
               contracts_findings("Cadence.Platform.Accounts.Membership"),
               &(&1.kind == :contracts_purity)
             )
    end

    test "a non-Contracts module is not held to the rule" do
      graph = %{"lib/c.ex" => %{"lib/t.ex" => "runtime"}, "lib/t.ex" => %{}}

      modules = %{
        "lib/c.ex" => "Cadence.Control.Contacts.Planner",
        "lib/t.ex" => "Cadence.Control.Contacts.Vocabulary"
      }

      assert analyze(graph, modules).findings == []
    end
  end

  describe "contracts environment reads" do
    defp environment_findings(source, module \\ "Cadence.Control.Commanding.Contracts.Order") do
      graph = %{"lib/c.ex" => %{}}

      analyze(graph, %{"lib/c.ex" => module}, read_source: sources(%{"lib/c.ex" => source})).findings
    end

    test "a Contracts module may not read application or system environment" do
      assert [%{kind: :contracts_purity, label: label}] =
               environment_findings("""
               defmodule Cadence.Control.Commanding.Contracts.Order do
                 def window, do: Application.get_env(:cadence_control, :window, 10)
               end
               """)

      assert label =~ "Application.get_env"

      assert [%{kind: :contracts_purity}] =
               environment_findings("""
               defmodule Cadence.Control.Commanding.Contracts.Order do
                 def home, do: System.fetch_env!("HOME")
               end
               """)
    end

    test "clock and id calls, docs and non-Contracts modules are not environment reads" do
      clock = """
      defmodule Cadence.Control.Commanding.Contracts.Order do
        @moduledoc "Never calls Application.get_env/2."
        def now, do: {DateTime.utc_now(), System.system_time(:second), System.unique_integer()}
      end
      """

      assert environment_findings(clock) == []

      reader = """
      defmodule Cadence.Control.Commanding do
        def window, do: Application.get_env(:cadence_control, :window, 10)
      end
      """

      assert environment_findings(reader, "Cadence.Control.Commanding") == []
    end
  end

  describe "report" do
    defp report(opts \\ []) do
      graph = %{"lib/a.ex" => %{"lib/b.ex" => "runtime"}, "lib/b.ex" => %{}}

      modules = %{
        "lib/a.ex" => "CadenceWeb.Thing",
        "lib/b.ex" => "Cadence.Control.Commanding.Queue"
      }

      Report.build(analyze(graph, modules, opts))
    end

    test "a clean tree shows zeros on the line the gate parses" do
      graph = %{"lib/a.ex" => %{}}
      analysis = analyze(graph, %{"lib/a.ex" => "Cadence.Control.A"})
      %{failures: [], lines: [summary]} = Report.build(analysis)

      assert summary =~ "dependency boundaries: 0 surface edges"

      assert summary =~ "0 contracts purity edges"

      assert summary =~
               "0 raw sql table edges, 0 schema prefix mismatches, 0 config inversion edges."

      refute Regex.match?(
               ~r/(^|[ ,])[1-9][0-9]* /,
               String.replace(summary, ~r/^.*boundaries:/, "")
             )
    end

    test "a finding fails and shows in the summary count" do
      %{failures: failures, lines: [summary | _]} = report()

      assert summary =~ "1 surface edges"
      assert [failure] = failures
      assert failure =~ "surface: CadenceWeb.Thing -> Cadence.Control.Commanding.Queue"
    end
  end
end
