defmodule Cadence.Workspace.Dashboards.DashboardExportTest do
  use ExUnit.Case, async: true

  alias Cadence.Workspace.DashboardDefinitions.Contracts.Document
  alias Cadence.Workspace.DashboardDefinitions.DocumentCodec

  test "governed export round-trips binding semantics and rejects tampering" do
    document = %Document{
      dashboard_id: "dashboard-flight-power",
      organization_id: "org-flight",
      mission_id: "mission-flight",
      name: "Flight power",
      defaults: %{"time" => %{"mode" => "live"}},
      metadata: %{"version" => 7}
    }

    assert {:ok, json} =
             DocumentCodec.encode_bundle(document,
               exported_at: ~U[2026-08-01 12:00:00Z],
               exported_by: "user-1"
             )

    assert {:ok, %Document{} = decoded} = DocumentCodec.decode_import(json)
    assert decoded.dashboard_id == document.dashboard_id
    assert decoded.defaults == document.defaults

    bundle = Jason.decode!(json)
    tampered = put_in(bundle, ["document", "defaults", "time", "mode"], "archive")

    assert {:error, :dashboard_export_binding_semantics_mismatch} =
             tampered |> Jason.encode!() |> DocumentCodec.decode_import()
  end

  test "legacy raw documents remain valid import inputs" do
    document = %Document{
      dashboard_id: "dashboard-legacy",
      organization_id: "org-legacy",
      mission_id: "mission-legacy",
      name: "Legacy raw document"
    }

    assert {:ok, json} = DocumentCodec.encode(document)

    assert {:ok, %Document{name: "Legacy raw document"}} =
             DocumentCodec.decode_import(json)
  end
end
