defmodule Cadence.Platform.Architecture.SqlTablesTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Architecture.SqlTables

  @owners %{
    "mission_providers" => "Cadence.Management.Providers.ProviderRow",
    "comms_transports" => "Cadence.Management.Comms.TransportRow",
    "contacts" => "Cadence.Control.Contacts.ContactRow"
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
      file("Cadence.Management.Providers.ProviderRow", :management),
      file("Cadence.Management.Comms.TransportRow", :management),
      file("Cadence.Control.Contacts.ContactRow", :control)
    ]
  end

  defp run(module, layer, code) do
    source = fn path -> if path == "lib/#{module}.ex", do: code end
    files = [file(module, layer) | owner_files()]
    SqlTables.findings(files, @owners, source)
  end

  test "another feature's table in a SQL string fails" do
    assert [%{kind: :sql_table, sink_module: "Cadence.Management.Providers.ProviderRow"}] =
             run("Cadence.Control.Ephemeris", :control, ~S|
               def q, do: Repo.query!("SELECT 1 FROM mission_providers p WHERE p.x = $1", [1])
             |)
  end

  test "heredocs, JOINs and interpolation around the table are scanned" do
    assert [_, _] =
             run("Cadence.Control.Ephemeris", :control, ~S|
               def q(scope) do
                 sql = """
                 SELECT a.id FROM contacts a
                 JOIN comms_transports t ON t.id = a.transport_id AND #{scope}
                 """
                 Repo.query!(sql)
               end
             |)
  end

  test "`x in \"table\"` sources are scanned, a feature's own table is free" do
    assert [_] =
             run("Cadence.Control.Ephemeris", :control, ~S|
               def q, do: from(p in "mission_providers", select: p.id)
             |)

    assert [] ==
             run("Cadence.Management.Providers", :management, ~S|
               def q, do: from(p in "mission_providers", select: p.id)
             |)
  end

  test "documentation and prose strings are not SQL" do
    assert [] ==
             run("Cadence.Control.Ephemeris", :control, ~S|
               @moduledoc "Reads from mission_providers and joins comms_transports."
               def q, do: "no longer from mission_providers"
             |)
  end

  test "Reads may read any table" do
    assert [] ==
             run("Cadence.Reads.Screens", :reads, ~S|
               def q, do: Repo.query!("SELECT 1 FROM mission_providers p JOIN comms_transports t ON true")
             |)
  end

  test "Reads writing another layer's table fails, in SQL and in insert_all" do
    assert [%{kind: :sql_table}] =
             run("Cadence.Reads.Screens", :reads, ~S|
               def q, do: Repo.query!("UPDATE contacts SET state = 'x' WHERE id = $1", [1])
             |)

    assert [%{kind: :sql_table}] =
             run("Cadence.Reads.Screens", :reads, ~S|
               def q(rows), do: Repo.insert_all("contacts", rows)
             |)
  end

  test "composition is exempt" do
    assert [] ==
             run("Cadence.Smoke.Thing", :composition, ~S|
               def q, do: Repo.query!("DELETE FROM contacts")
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

  test "owners come from the compiled schemas" do
    {owners, conflicts} = SqlTables.owners(["Cadence.Control.Ephemeris.StateRow", "Cadence.Nope"])
    assert Map.has_key?(owners, "provider_ephemeris_states")
    assert conflicts == []
  end
end
