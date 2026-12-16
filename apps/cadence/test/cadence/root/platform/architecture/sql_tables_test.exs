# planes:home root
defmodule Cadence.Platform.Architecture.SqlTablesTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.SqlTables

  @owners %{
    "mission_providers" => {"Cadence.GroundNetwork.ProviderSetup.ProviderRow", "ground_network"},
    "comms_transports" => {"Cadence.GroundNetwork.Comms.TransportRow", "ground_network"},
    "passes" => {"Cadence.Contacts.Passes.PassRow", "contacts"}
  }

  defp file(module, layer) do
    %{path: "lib/#{module}.ex", module: module, layer: layer, feature: feature(module)}
  end

  defp feature(module) do
    case String.split(module, ".") do
      ["Cadence", layer, feature | _] -> layer <> "." <> feature
      _ -> nil
    end
  end

  defp owner_files do
    [
      file("Cadence.GroundNetwork.ProviderSetup.ProviderRow", :area),
      file("Cadence.GroundNetwork.Comms.TransportRow", :area),
      file("Cadence.Contacts.Passes.PassRow", :area)
    ]
  end

  defp run(module, layer, code), do: run_file(file(module, layer), code)

  defp run_read(module, code), do: run_file(Map.put(file(module, :area), :read?, true), code)

  defp run_file(file, code) do
    source = fn path -> if path == file.path, do: code end
    SqlTables.findings([file | owner_files()], @owners, source)
  end

  test "another feature's table in a SQL string fails" do
    assert [%{kind: :sql_table, sink_module: "Cadence.GroundNetwork.ProviderSetup.ProviderRow"}] =
             run("Cadence.GroundNetwork.Ephemeris", :area, ~S|
               def q, do: Repo.query!("SELECT 1 FROM ground_network.mission_providers p WHERE p.x = $1", [1])
             |)
  end

  test "heredocs, JOINs and interpolation around the table are scanned" do
    assert [_, _] =
             run("Cadence.GroundNetwork.Ephemeris", :area, ~S|
               def q(scope) do
                 sql = """
                 SELECT a.id FROM contacts.passes a
                 JOIN ground_network.comms_transports t ON t.id = a.transport_id AND #{scope}
                 """
                 Repo.query!(sql)
               end
             |)
  end

  test "`x in \"table\"` sources are scanned, a feature's own table is free" do
    assert [_] =
             run("Cadence.GroundNetwork.Ephemeris", :area, ~S|
               def q, do: from(p in "mission_providers", prefix: "ground_network", select: p.id)
             |)

    assert [] ==
             run("Cadence.GroundNetwork.ProviderSetup", :area, ~S|
               def q, do: from(p in "mission_providers", prefix: "ground_network", select: p.id)
             |)
  end

  test "documentation and prose strings are not SQL" do
    assert [] ==
             run("Cadence.GroundNetwork.Ephemeris", :area, ~S|
               @moduledoc "Reads from mission_providers and joins comms_transports."
               def q, do: "no longer from mission_providers"
             |)
  end

  test "a read feature may read other features' tables" do
    assert [] ==
             run_read("Cadence.GroundNetwork.Screens", ~S|
               def q, do: Repo.query!("SELECT 1 FROM ground_network.mission_providers p JOIN ground_network.comms_transports t ON true")
             |)
  end

  test "a feature the area map gives the read role may read any table, and only a read table it may write" do
    plain = file("Cadence.MissionRuntime.ProtocolAnomalies", :area)
    reader = Map.put(plain, :read?, true)
    only = fn code -> fn path -> if path == plain.path, do: code end end
    read = only.(~S|def q, do: Repo.query!("SELECT 1 FROM ground_network.mission_providers p")|)
    write = only.(~S|def q, do: Repo.query!("UPDATE contacts.passes SET state = 'x'")|)

    assert [] == SqlTables.findings([reader | owner_files()], @owners, read)
    assert [%{kind: :sql_table}] = SqlTables.findings([reader | owner_files()], @owners, write)
    assert [%{kind: :sql_table}] = SqlTables.findings([plain | owner_files()], @owners, read)
  end

  test "any feature may read the fleet directory's views" do
    owners = %{
      "fleet_spacecraft_directory" => {"Cadence.Fleet.Directory.SpacecraftView", "fleet"}
    }

    thing = file("Cadence.Fleet.Thing", :area)
    files = [thing, file("Cadence.Fleet.Directory.SpacecraftView", :area)]
    only = fn code -> fn path -> if path == thing.path, do: code end end

    read =
      only.(
        ~S|def q, do: from(r in "fleet_spacecraft_directory", prefix: "fleet", select: r.scid)|
      )

    write =
      only.(~S|def q, do: Repo.query!("UPDATE fleet.fleet_spacecraft_directory SET scid = 1")|)

    assert [] == SqlTables.findings(files, owners, read)
    assert [%{kind: :sql_table}] = SqlTables.findings(files, owners, write)
  end

  test "a read feature writing another feature's table fails, in SQL and in insert_all" do
    assert [%{kind: :sql_table}] =
             run_read("Cadence.GroundNetwork.Screens", ~S|
               def q, do: Repo.query!("UPDATE contacts.passes SET state = 'x' WHERE id = $1", [1])
             |)

    assert [%{kind: :sql_table}] =
             run_read("Cadence.GroundNetwork.Screens", ~S|
               def q(rows), do: Repo.insert_all("passes", rows, prefix: "contacts")
             |)
  end

  test "an unqualified table name fails, whatever its owner" do
    assert [%{kind: :sql_table, label: label}] =
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: Repo.query!("SELECT 1 FROM passes WHERE id = $1", [1])
             |)

    assert label =~ "unqualified"
    assert label =~ "contacts.passes"

    assert [%{kind: :sql_table}] =
             run_read("Cadence.GroundNetwork.Screens", ~S|
               def q, do: Repo.query!("SELECT 1 FROM mission_providers")
             |)
  end

  test "a qualifier that is not the owner's schema fails" do
    assert [%{kind: :sql_table, label: label}] =
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: Repo.query!("SELECT 1 FROM data_connections.passes")
             |)

    assert label =~ "not data_connections"
  end

  test "a qualified table nobody owns fails; a CTE or function name does not" do
    assert [%{kind: :sql_table, label: label}] =
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: Repo.query!("SELECT 1 FROM contacts.mystery")
             |)

    assert label =~ "no owning schema module"

    assert [] ==
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: Repo.query!("WITH doomed AS (SELECT 1) SELECT * FROM doomed, unnest($1)")
             |)
  end

  test "string sources need their prefix, in from, join and keyword joins and insert_all" do
    assert [_] =
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: from(c in "passes", select: c.id)
             |)

    assert [] ==
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: from(c in "passes", prefix: "contacts", select: c.id)
             |)

    assert [_] =
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: from(c in "passes", prefix: "contacts", left_join: t in "comms_transports", on: true)
             |)

    assert [%{label: label}] =
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: from(c in "passes", prefix: "contacts", left_join: t in "comms_transports", prefix: "ground_network", on: true, select: c.id)
             |)

    assert label =~ "belongs to"

    assert [%{label: label}] =
             run("Cadence.Contacts.Passes", :area, ~S|
               def q(rows), do: Repo.insert_all("passes", rows)
             |)

    assert label =~ "unqualified"

    assert [] ==
             run("Cadence.Contacts.Passes", :area, ~S|
               def q(q), do: join(q, :left, [c], t in "passes", prefix: "contacts", on: true)
             |)
  end

  test "a `{table, Schema}` source takes its schema's prefix" do
    assert [] ==
             run("Cadence.Contacts.Passes", :area, ~S|
               def q, do: from(c in {"passes", Row}, select: c.id)
             |)
  end

  test "composition is exempt" do
    assert [] ==
             run("Cadence.Smoke.Thing", :composition, ~S|
               def q, do: Repo.query!("DELETE FROM contacts.passes")
             |)
  end

  test "a table with schemas in two features is a finding" do
    files = [file("Cadence.Contacts.A.Row", :area), file("Cadence.Contacts.B.Row", :area)]

    assert [%{kind: :sql_table}] =
             SqlTables.conflict_findings(
               [{"t", ["Cadence.Contacts.A.Row", "Cadence.Contacts.B.Row"]}],
               files
             )
  end

  test "owners come from the compiled schemas, with their schema" do
    {owners, conflicts} =
      SqlTables.owners(["Cadence.GroundNetwork.Ephemeris.StateRow", "Cadence.Nope"])

    assert {"Cadence.GroundNetwork.Ephemeris.StateRow", "ground_network"} =
             owners["provider_ephemeris_states"]

    assert conflicts == []
  end

  test "a schema module's prefix must be its area's schema" do
    ground = fn module -> module |> file(:area) |> Map.put(:area, "ground_network") end

    assert [] ==
             SqlTables.prefix_findings(
               [
                 "Cadence.GroundNetwork.Ephemeris.StateRow",
                 "Cadence.GroundNetwork.ProviderSetup.ProviderRow"
               ],
               [
                 ground.("Cadence.GroundNetwork.Ephemeris.StateRow"),
                 ground.("Cadence.GroundNetwork.ProviderSetup.ProviderRow")
               ]
             )

    # StateRow's prefix is "ground_network"; a file of the contacts area claiming it is a finding.
    assert [%{kind: :schema_prefix, label: label}] =
             SqlTables.prefix_findings(
               ["Cadence.GroundNetwork.Ephemeris.StateRow"],
               [
                 "Cadence.GroundNetwork.Ephemeris.StateRow"
                 |> file(:area)
                 |> Map.put(:area, "contacts")
               ]
             )

    assert label =~ "must be \"contacts\""
  end

  describe "the cross-schema rule" do
    defp area_file(module, area), do: module |> file(:area) |> Map.put(:area, area)

    defp area_run(module, area, code, extra \\ %{}) do
      source = fn path -> if path == "lib/#{module}.ex", do: code end
      files = [module |> area_file(area) |> Map.merge(extra) | owner_files()]
      SqlTables.findings(files, @owners, source)
    end

    test "a file names only its own area's tables, Platform's and the directory views" do
      other = ~S|def q, do: Repo.query!("SELECT 1 FROM ground_network.mission_providers")|

      assert [%{kind: :sql_table, label: label}] =
               area_run("Cadence.Contacts.Thing", "contacts", other)

      assert label =~ "another area's schema than contacts"

      assert [] ==
               area_run("Cadence.GroundNetwork.Thing", "ground_network", other, %{read?: true})
    end

    test "a read-role file of another area is a finding too" do
      other = ~S|def q, do: Repo.query!("SELECT 1 FROM ground_network.mission_providers")|

      assert [%{kind: :sql_table}] =
               area_run("Cadence.Workspace.Screen", "workspace", other, %{read?: true})
    end

    test "Platform's tables and the fleet directory's views are free for every area" do
      owners = %{
        "fleet_spacecraft_directory" => {"Cadence.Fleet.Directory.SpacecraftView", "fleet"},
        "organizations" => {"Cadence.Platform.Organizations.OrganizationRow", "platform"}
      }

      thing = "Cadence.Contacts.Thing" |> area_file("contacts") |> Map.put(:read?, true)

      files = [
        thing,
        file("Cadence.Fleet.Directory.SpacecraftView", :area),
        file("Cadence.Platform.Organizations.OrganizationRow", :area)
      ]

      code = ~S|
        def q, do: from(r in "fleet_spacecraft_directory", prefix: "fleet", select: r.scid)
        def o, do: Repo.query!("SELECT 1 FROM platform.organizations")
      |

      assert [] == SqlTables.findings(files, owners, &if(&1 == thing.path, do: code))
    end

    test "inside one area any role may join the area's tables; writing a sibling's table fails" do
      owners = %{
        "passes" => {"Cadence.Contacts.Passes.PassRow", "contacts"},
        "bookings" => {"Cadence.Contacts.Bookings.BookingRow", "contacts"}
      }

      thing = area_file("Cadence.Contacts.Thing", "contacts")

      files = [
        thing,
        area_file("Cadence.Contacts.Passes.PassRow", "contacts"),
        area_file("Cadence.Contacts.Bookings.BookingRow", "contacts")
      ]

      only = fn code -> fn path -> if path == thing.path, do: code end end

      join =
        only.(
          ~S|def q, do: Repo.query!("SELECT 1 FROM contacts.passes p JOIN contacts.bookings b ON true")|
        )

      write = only.(~S|def q, do: Repo.query!("UPDATE contacts.passes SET state = 'x'")|)

      assert [] == SqlTables.findings(files, owners, join)
      assert [%{kind: :sql_table, label: label}] = SqlTables.findings(files, owners, write)
      assert label =~ "belongs to Contacts.Passes"
    end
  end
end
