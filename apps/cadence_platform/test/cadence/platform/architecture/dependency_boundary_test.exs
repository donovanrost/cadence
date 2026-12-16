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
    "lib/q.ex" => "Cadence.Commanding.Queue.Release",
    "lib/top.ex" => "Cadence.Commanding.Queue",
    "lib/c.ex" => "Cadence.Commanding.Queue.Contracts.Order"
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

  test "the Mission runtime's internals are open to runtime plug-ins only: a runtime-role feature is sealed too" do
    graph = %{
      "lib/rt.ex" => %{"lib/internal.ex" => "runtime"},
      "lib/plug.ex" => %{"lib/internal.ex" => "runtime"},
      "lib/other.ex" => %{"lib/internal.ex" => "runtime"}
    }

    modules = %{
      "lib/rt.ex" => "Cadence.Telemetry.Storage",
      "lib/plug.ex" => "Cadence.Telemetry.Limits.Runtime.Plugin",
      "lib/other.ex" => "Cadence.Telemetry.Limits.Rules",
      "lib/internal.ex" => "Cadence.MissionRuntime.Engine.PathCoordinator"
    }

    areas = %{
      "Telemetry.Storage" => "telemetry",
      "Telemetry.Limits" => "telemetry",
      "MissionRuntime.Engine" => "mission_runtime"
    }

    findings = analyze(graph, modules, feature_areas: areas).findings

    assert [
             %{kind: :surface, source_module: "Cadence.Telemetry.Limits.Rules"},
             %{kind: :surface, source_module: "Cadence.Telemetry.Storage"}
           ] = Enum.sort_by(findings, & &1.source_module)
  end

  test "another area reaches a feature through its top module and Contracts only" do
    graph = %{
      "lib/a.ex" => %{"lib/top.ex" => "runtime", "lib/c.ex" => "export", "lib/i.ex" => "runtime"}
    }

    modules = %{
      "lib/a.ex" => "Cadence.Contacts.Schedule",
      "lib/top.ex" => "Cadence.Fleet.Spacecraft",
      "lib/c.ex" => "Cadence.Fleet.Spacecraft.Contracts.Ref",
      "lib/i.ex" => "Cadence.Fleet.Spacecraft.Store"
    }

    areas = %{"Contacts.Schedule" => "contacts", "Fleet.Spacecraft" => "fleet"}

    assert [%{kind: :surface, sink_module: "Cadence.Fleet.Spacecraft.Store"}] =
             analyze(graph, modules, feature_areas: areas).findings

    # a read-role feature of another area is sealed too: only the console may reach its screens
    read = MapSet.new(["Fleet.Spacecraft"])

    assert [%{kind: :surface, sink_module: "Cadence.Fleet.Spacecraft.Store"}] =
             analyze(graph, modules, feature_areas: areas, read_features: read).findings
  end

  test "two features of one area are not a surface edge (the sibling count is informational)" do
    graph = %{"lib/a.ex" => %{"lib/i.ex" => "runtime"}}

    modules = %{
      "lib/a.ex" => "Cadence.Fleet.Spacecraft",
      "lib/i.ex" => "Cadence.Fleet.Revisions.Store"
    }

    areas = %{"Fleet.Spacecraft" => "fleet", "Fleet.Revisions" => "fleet"}
    assert analyze(graph, modules, feature_areas: areas).findings == []
  end

  test "composition is exempt and unclassified modules fail" do
    graph = %{
      "lib/a.ex" => %{"lib/b.ex" => "runtime"},
      "lib/b.ex" => %{"lib/c.ex" => "runtime"},
      "lib/c.ex" => %{}
    }

    modules = %{
      "lib/a.ex" => "Cadence.Application",
      "lib/b.ex" => "Cadence.Telemetry.Storage",
      "lib/c.ex" => "Cadence.Mystery.Thing"
    }

    assert kinds(analyze(graph, modules)) == [:unclassified_module]
  end

  test "every feature is sealed: an internal sink is a surface edge" do
    assert [%{kind: :surface, sink_module: "Cadence.Commanding.Queue.Release"}] =
             analyze(@surface_graph, @surface_modules).findings
  end

  test "Platform features are sealed too" do
    graph = %{"lib/a.ex" => %{"lib/p.ex" => "runtime"}, "lib/p.ex" => %{}}

    modules = %{
      "lib/a.ex" => "Cadence.Fleet.Thing",
      "lib/p.ex" => "Cadence.Platform.Secrets.Resolver"
    }

    assert [%{kind: :surface}] = analyze(graph, modules).findings
  end

  test "the console reaches a read feature's modules, an area's other features are sealed" do
    graph = %{"lib/w.ex" => %{"lib/r.ex" => "runtime"}, "lib/r.ex" => %{}}

    modules = %{
      "lib/w.ex" => "CadenceWeb.Thing",
      "lib/r.ex" => "Cadence.Workspace.Dashboards.Sources.Telemetry"
    }

    assert analyze(graph, modules, read_features: MapSet.new(["Workspace.Dashboards"])).findings ==
             []
  end

  test "a schema is internal to its feature, except for read features of its own area" do
    graph = %{
      "lib/same.ex" => %{"lib/row.ex" => "runtime"},
      "lib/other.ex" => %{"lib/row.ex" => "runtime"},
      "lib/reads.ex" => %{"lib/row.ex" => "runtime"},
      "lib/row.ex" => %{}
    }

    modules = %{
      "lib/same.ex" => "Cadence.Contacts.Schedule.Planner",
      "lib/other.ex" => "Cadence.GroundNetwork.Providers.Sync",
      "lib/reads.ex" => "Cadence.Contacts.ScheduleViews.Screens",
      "lib/row.ex" => "Cadence.Contacts.Schedule.ContactRow"
    }

    files = %{"lib/row.ex" => "defmodule X do\n  use Ecto.Schema\nend\n"}

    result =
      analyze(graph, modules,
        read_source: sources(files),
        read_features: MapSet.new(["Contacts.ScheduleViews"])
      )

    assert Enum.any?(
             result.findings,
             &(&1.kind == :schema_internal and
                 &1.source_module == "Cadence.GroundNetwork.Providers.Sync")
           )

    refute Enum.any?(
             result.findings,
             &(&1.source_module == "Cadence.Contacts.ScheduleViews.Screens")
           )
  end

  test "a read feature writing another feature's schema is flagged, reading is not" do
    graph = %{
      "lib/w.ex" => %{"lib/row.ex" => "runtime"},
      "lib/r.ex" => %{"lib/row.ex" => "runtime"},
      "lib/row.ex" => %{}
    }

    modules = %{
      "lib/w.ex" => "Cadence.Contacts.ScheduleViews.Writer",
      "lib/r.ex" => "Cadence.Contacts.ScheduleViews.Reader",
      "lib/row.ex" => "Cadence.Contacts.Schedule.ContactRow"
    }

    files = %{
      "lib/row.ex" => "use Ecto.Schema",
      "lib/w.ex" => """
      defmodule Cadence.Contacts.ScheduleViews.Writer do
        alias Cadence.Contacts.Schedule.ContactRow
        def go(row), do: Cadence.Platform.Repo.delete(ContactRow.changeset(row))
      end
      """,
      "lib/r.ex" => """
      defmodule Cadence.Contacts.ScheduleViews.Reader do
        alias Cadence.Contacts.Schedule.ContactRow
        def go, do: Cadence.Platform.Repo.all(ContactRow)
      end
      """
    }

    assert [%{kind: :reads_write, source_module: "Cadence.Contacts.ScheduleViews.Writer"}] =
             analyze(graph, modules,
               read_source: sources(files),
               read_features: MapSet.new(["Contacts.ScheduleViews"])
             ).findings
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
        "lib/c.ex" => "Cadence.Contacts.Schedule.Contracts.Window",
        "lib/t.ex" => sink_module
      }

      analyze(graph, modules).findings
    end

    test "a Contracts module may reference Contracts, Platform top modules and libraries" do
      assert contracts_findings("Cadence.Commanding.Queue.Contracts.Order") == []
      assert contracts_findings("Cadence.Platform.Accounts") == []
      assert contracts_findings("Cadence.Platform.Accounts.Contracts.ActorRef") == []
    end

    test "a Contracts module referencing a feature internal fails" do
      assert [
               %{
                 kind: :contracts_purity,
                 sink_module: "Cadence.Contacts.Schedule.Vocabulary"
               }
             ] =
               contracts_findings("Cadence.Contacts.Schedule.Vocabulary")
    end

    test "a Contracts module referencing a same-layer top module or a Platform internal fails" do
      assert [%{kind: :contracts_purity}] = contracts_findings("Cadence.Commanding.Queue")

      assert Enum.any?(
               contracts_findings("Cadence.Platform.Accounts.Membership"),
               &(&1.kind == :contracts_purity)
             )
    end

    test "a non-Contracts module is not held to the rule" do
      graph = %{"lib/c.ex" => %{"lib/t.ex" => "runtime"}, "lib/t.ex" => %{}}

      modules = %{
        "lib/c.ex" => "Cadence.Contacts.Schedule.Planner",
        "lib/t.ex" => "Cadence.Contacts.Schedule.Vocabulary"
      }

      assert analyze(graph, modules).findings == []
    end
  end

  describe "contracts environment reads" do
    defp environment_findings(source, module \\ "Cadence.Commanding.Queue.Contracts.Order") do
      graph = %{"lib/c.ex" => %{}}

      analyze(graph, %{"lib/c.ex" => module}, read_source: sources(%{"lib/c.ex" => source})).findings
    end

    test "a Contracts module may not read application or system environment" do
      assert [%{kind: :contracts_purity, label: label}] =
               environment_findings("""
               defmodule Cadence.Commanding.Queue.Contracts.Order do
                 def window, do: Application.get_env(:cadence_commanding, :window, 10)
               end
               """)

      assert label =~ "Application.get_env"

      assert [%{kind: :contracts_purity}] =
               environment_findings("""
               defmodule Cadence.Commanding.Queue.Contracts.Order do
                 def home, do: System.fetch_env!("HOME")
               end
               """)
    end

    test "clock and id calls, docs and non-Contracts modules are not environment reads" do
      clock = """
      defmodule Cadence.Commanding.Queue.Contracts.Order do
        @moduledoc "Never calls Application.get_env/2."
        def now, do: {DateTime.utc_now(), System.system_time(:second), System.unique_integer()}
      end
      """

      assert environment_findings(clock) == []

      reader = """
      defmodule Cadence.Commanding.Queue do
        def window, do: Application.get_env(:cadence_commanding, :window, 10)
      end
      """

      assert environment_findings(reader, "Cadence.Commanding.Queue") == []
    end
  end

  describe "report" do
    defp report(opts \\ []) do
      graph = %{"lib/a.ex" => %{"lib/b.ex" => "runtime"}, "lib/b.ex" => %{}}

      modules = %{
        "lib/a.ex" => "CadenceWeb.Thing",
        "lib/b.ex" => "Cadence.Commanding.Queue.Release"
      }

      Report.build(analyze(graph, modules, opts))
    end

    test "a clean tree shows zeros on the line the gate parses" do
      graph = %{"lib/a.ex" => %{}}
      analysis = analyze(graph, %{"lib/a.ex" => "Cadence.Fleet.A"})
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
      assert failure =~ "surface: CadenceWeb.Thing -> Cadence.Commanding.Queue.Release"
    end
  end
end
