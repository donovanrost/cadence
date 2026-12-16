# planes:home root
defmodule Cadence.Platform.Architecture.SqlTablesTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.SqlTables

  @owners %{
    "mission_providers" => {"Cadence.GroundNetwork.ProviderSetup.ProviderRow", "management"},
    "comms_transports" => {"Cadence.GroundNetwork.Comms.TransportRow", "management"},
    "contacts" => {"Cadence.Control.Contacts.ContactRow", "control"}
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
      file("Cadence.GroundNetwork.ProviderSetup.ProviderRow", :management),
      file("Cadence.GroundNetwork.Comms.TransportRow", :management),
      file("Cadence.Control.Contacts.ContactRow", :control)
    ]
  end

  defp run(module, layer, code) do
    source = fn path -> if path == "lib/#{module}.ex", do: code end
    files = [file(module, layer) | owner_files()]
    SqlTables.findings(files, @owners, source)
  end

  test "another feature's table in a SQL string fails" do
    assert [%{kind: :sql_table, sink_module: "Cadence.GroundNetwork.ProviderSetup.ProviderRow"}] =
             run("Cadence.GroundNetwork.Ephemeris", :control, ~S|
               def q, do: Repo.query!("SELECT 1 FROM management.mission_providers p WHERE p.x = $1", [1])
             |)
  end

  test "heredocs, JOINs and interpolation around the table are scanned" do
    assert [_, _] =
             run("Cadence.GroundNetwork.Ephemeris", :control, ~S|
               def q(scope) do
                 sql = """
                 SELECT a.id FROM control.contacts a
                 JOIN management.comms_transports t ON t.id = a.transport_id AND #{scope}
                 """
                 Repo.query!(sql)
               end
             |)
  end

  test "`x in \"table\"` sources are scanned, a feature's own table is free" do
    assert [_] =
             run("Cadence.GroundNetwork.Ephemeris", :control, ~S|
               def q, do: from(p in "mission_providers", prefix: "management", select: p.id)
             |)

    assert [] ==
             run("Cadence.GroundNetwork.ProviderSetup", :management, ~S|
               def q, do: from(p in "mission_providers", prefix: "management", select: p.id)
             |)
  end

  test "documentation and prose strings are not SQL" do
    assert [] ==
             run("Cadence.GroundNetwork.Ephemeris", :control, ~S|
               @moduledoc "Reads from mission_providers and joins comms_transports."
               def q, do: "no longer from mission_providers"
             |)
  end

  test "Reads may read any table" do
    assert [] ==
             run("Cadence.Reads.Screens", :reads, ~S|
               def q, do: Repo.query!("SELECT 1 FROM management.mission_providers p JOIN management.comms_transports t ON true")
             |)
  end

  test "a feature the area map gives the read role may read any table, and only a read table it may write" do
    plain = file("Cadence.MissionRuntime.ProtocolAnomalies", :area)
    reader = Map.put(plain, :read?, true)
    only = fn code -> fn path -> if path == plain.path, do: code end end
    read = only.(~S|def q, do: Repo.query!("SELECT 1 FROM management.mission_providers p")|)
    write = only.(~S|def q, do: Repo.query!("UPDATE control.contacts SET state = 'x'")|)

    assert [] == SqlTables.findings([reader | owner_files()], @owners, read)
    assert [%{kind: :sql_table}] = SqlTables.findings([reader | owner_files()], @owners, write)
    assert [%{kind: :sql_table}] = SqlTables.findings([plain | owner_files()], @owners, read)
  end

  test "any feature may read the fleet directory's views" do
    owners = %{
      "fleet_spacecraft_directory" => {"Cadence.Fleet.Directory.SpacecraftView", "management"}
    }

    thing = file("Cadence.Control.Thing", :control)
    files = [thing, file("Cadence.Fleet.Directory.SpacecraftView", :management)]
    only = fn code -> fn path -> if path == thing.path, do: code end end

    read =
      only.(
        ~S|def q, do: from(r in "fleet_spacecraft_directory", prefix: "management", select: r.scid)|
      )

    write =
      only.(
        ~S|def q, do: Repo.query!("UPDATE management.fleet_spacecraft_directory SET scid = 1")|
      )

    assert [] == SqlTables.findings(files, owners, read)
    assert [%{kind: :sql_table}] = SqlTables.findings(files, owners, write)
  end

  test "Reads writing another layer's table fails, in SQL and in insert_all" do
    assert [%{kind: :sql_table}] =
             run("Cadence.Reads.Screens", :reads, ~S|
               def q, do: Repo.query!("UPDATE control.contacts SET state = 'x' WHERE id = $1", [1])
             |)

    assert [%{kind: :sql_table}] =
             run("Cadence.Reads.Screens", :reads, ~S|
               def q(rows), do: Repo.insert_all("contacts", rows, prefix: "control")
             |)
  end

  test "an unqualified table name fails, whatever its owner" do
    assert [%{kind: :sql_table, label: label}] =
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: Repo.query!("SELECT 1 FROM contacts WHERE id = $1", [1])
             |)

    assert label =~ "unqualified"
    assert label =~ "control.contacts"

    assert [%{kind: :sql_table}] =
             run("Cadence.Reads.Screens", :reads, ~S|
               def q, do: Repo.query!("SELECT 1 FROM mission_providers")
             |)
  end

  test "a qualifier that is not the owner's schema fails" do
    assert [%{kind: :sql_table, label: label}] =
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: Repo.query!("SELECT 1 FROM data.contacts")
             |)

    assert label =~ "not data"
  end

  test "a qualified table nobody owns fails; a CTE or function name does not" do
    assert [%{kind: :sql_table, label: label}] =
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: Repo.query!("SELECT 1 FROM control.mystery")
             |)

    assert label =~ "no owning schema module"

    assert [] ==
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: Repo.query!("WITH doomed AS (SELECT 1) SELECT * FROM doomed, unnest($1)")
             |)
  end

  test "string sources need their prefix, in from, join and keyword joins and insert_all" do
    assert [_] =
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: from(c in "contacts", select: c.id)
             |)

    assert [] ==
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: from(c in "contacts", prefix: "control", select: c.id)
             |)

    assert [_] =
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: from(c in "contacts", prefix: "control", left_join: t in "comms_transports", on: true)
             |)

    assert [%{label: label}] =
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: from(c in "contacts", prefix: "control", left_join: t in "comms_transports", prefix: "management", on: true, select: c.id)
             |)

    assert label =~ "belongs to"

    assert [%{label: label}] =
             run("Cadence.Control.Contacts", :control, ~S|
               def q(rows), do: Repo.insert_all("contacts", rows)
             |)

    assert label =~ "unqualified"

    assert [] ==
             run("Cadence.Control.Contacts", :control, ~S|
               def q(q), do: join(q, :left, [c], t in "contacts", prefix: "control", on: true)
             |)
  end

  test "a `{table, Schema}` source takes its schema's prefix" do
    assert [] ==
             run("Cadence.Control.Contacts", :control, ~S|
               def q, do: from(c in {"contacts", Row}, select: c.id)
             |)
  end

  test "composition is exempt" do
    assert [] ==
             run("Cadence.Smoke.Thing", :composition, ~S|
               def q, do: Repo.query!("DELETE FROM control.contacts")
             |)
  end

  test "a table with schemas in two features is a finding" do
    files = [file("Cadence.Control.A.Row", :control), file("Cadence.Control.B.Row", :control)]

    assert [%{kind: :sql_table}] =
             SqlTables.conflict_findings(
               [{"t", ["Cadence.Control.A.Row", "Cadence.Control.B.Row"]}],
               files
             )
  end

  test "owners come from the compiled schemas, with their schema" do
    {owners, conflicts} =
      SqlTables.owners(["Cadence.GroundNetwork.Ephemeris.StateRow", "Cadence.Nope"])

    assert {"Cadence.GroundNetwork.Ephemeris.StateRow", "control"} =
             owners["provider_ephemeris_states"]

    assert conflicts == []
  end

  test "a schema module's prefix must be its layer's schema" do
    files = [
      file("Cadence.GroundNetwork.Ephemeris.StateRow", :control),
      file("Cadence.GroundNetwork.ProviderSetup.ProviderRow", :management)
    ]

    assert [] ==
             SqlTables.prefix_findings(
               [
                 "Cadence.GroundNetwork.Ephemeris.StateRow",
                 "Cadence.GroundNetwork.ProviderSetup.ProviderRow"
               ],
               files
             )

    # StateRow is a Control schema (prefix "control"); claiming it as a Data file is a finding.
    assert [%{kind: :schema_prefix, label: label}] =
             SqlTables.prefix_findings(
               ["Cadence.GroundNetwork.Ephemeris.StateRow"],
               [file("Cadence.GroundNetwork.Ephemeris.StateRow", :data)]
             )

    assert label =~ "must be \"data\""
  end
end
