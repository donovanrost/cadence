defmodule CadenceWeb.ControlPlaneMissionDataApiTest do
  use CadenceWeb.ConnCase, async: false

  @moduletag :runtime
  @moduletag :tmp_dir

  import CadenceWeb.MissionReadModelFixtures

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet, CapabilityInstance}
  alias Cadence.Management.Catalog
  alias Cadence.Management.MissionModels
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Auth.ServiceIdentity
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.Platform.Organizations.Contracts.Organization
  alias Cadence.RootComposition
  alias Cadence.Semantics.MissionModelPlanDecoder
  alias CadenceWeb.TestFixtures

  # The dev ingest routes (a person's session, console API; #780) push one packet and one frame
  # through the real ingest path against an activated imported Mission Model, and the decoded
  # values are read back through the console API.
  defp assert_dev_telemetry_ingress(
         organization_id,
         mission_id,
         binding_set_id,
         binding_set_version
       ) do
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, %Organization{organization_id: organization_id})

    packet_hex =
      build_space_packet(42, 3, <<12.5::float-32, 1::size(1), 0::size(7)>>)
      |> Base.encode16(case: :lower)

    dev_ingress_conn =
      user
      |> TestFixtures.member_conn()
      |> post("/api/v1/missions/#{mission_id}/dev/space_packets", %{
        "space_packet" => %{
          "source_ref" => "station-a",
          "packet_hex" => packet_hex
        }
      })

    assert %{
             "data" => %{
               "raw_evidence" => %{
                 "mission_id" => ^mission_id,
                 "protocol_family" => "space_packet",
                 "direction" => "downlink",
                 "source_ref" => "station-a",
                 "raw_hex" => ^packet_hex
               },
               "packet_records" => [
                 %{
                   "mission_id" => ^mission_id,
                   "packet_kind" => "space_packet",
                   "apid" => 42,
                   "sequence_count" => 3,
                   "secondary_header" => false
                 }
               ],
               "dispatch_decisions" => [
                 %{
                   "binding_set_id" => ^binding_set_id,
                   "binding_set_version" => ^binding_set_version,
                   "status" => "matched"
                 }
               ],
               "outputs" => [
                 %{
                   "output_kind" => "telemetry_sample",
                   "point_name" => "THERM.temperature_c",
                   "raw_value" => 12.5,
                   "engineering_value" => 12.5
                 },
                 %{
                   "output_kind" => "telemetry_sample",
                   "point_name" => "THERM.heater_enabled",
                   "raw_value" => true,
                   "engineering_value" => true
                 }
               ]
             }
           } = json_response(dev_ingress_conn, 200)

    frame_size = 17

    tm_frame_hex =
      build_tm_single_frame(
        42,
        4,
        <<12.5::float-32, 1::size(1), 0::size(7)>>,
        frame_size
      )
      |> Base.encode16(case: :lower)

    dev_tm_ingress_conn =
      user
      |> TestFixtures.member_conn()
      |> post("/api/v1/missions/#{mission_id}/dev/tm_frames", %{
        "tm_frame" => %{
          "source_ref" => "station-b",
          "frame_hex" => tm_frame_hex,
          "frame_size" => frame_size,
          "ocf_length" => 0
        }
      })

    assert %{
             "data" => %{
               "raw_evidence" => %{
                 "mission_id" => ^mission_id,
                 "protocol_family" => "tm_transfer_frame",
                 "direction" => "downlink",
                 "source_ref" => "station-b",
                 "raw_hex" => ^tm_frame_hex
               },
               "transfer_frame_records" => [
                 %{
                   "mission_id" => ^mission_id,
                   "protocol_family" => "tm_transfer_frame",
                   "scid" => 11,
                   "vcid" => 2,
                   "frame_seq" => 0,
                   "raw_frame_length_bytes" => ^frame_size
                 }
               ],
               "protocol_anomalies" => [],
               "packet_records" => [
                 %{
                   "mission_id" => ^mission_id,
                   "packet_kind" => "space_packet",
                   "apid" => 42,
                   "sequence_count" => 4,
                   "secondary_header" => false
                 }
               ],
               "dispatch_decisions" => [
                 %{
                   "binding_set_id" => ^binding_set_id,
                   "binding_set_version" => ^binding_set_version,
                   "status" => "matched"
                 }
               ],
               "outputs" => [
                 %{
                   "output_kind" => "telemetry_sample",
                   "point_name" => "THERM.temperature_c",
                   "raw_value" => 12.5,
                   "engineering_value" => 12.5
                 },
                 %{
                   "output_kind" => "telemetry_sample",
                   "point_name" => "THERM.heater_enabled",
                   "raw_value" => true,
                   "engineering_value" => true
                 }
               ]
             }
           } = json_response(dev_tm_ingress_conn, 200)

    assert_console_reads(organization_id, mission_id)
  end

  # #748: the catalog goes in through the one API (/api/v1) as a mission-pinned service, an
  # opted-in action; the run's result document is read back from the domain, as the console read omits it.
  defp import_catalog!(conn, tmp_dir, organization_id, mission_id, file_name, yaml) do
    # /api/v1 admits a mission-pinned service only; the bootstrap identity spans the organization.
    {:ok, %{api_token: api_token}} =
      Auth.issue_service_identity(
        ServiceIdentity.new(%{
          service_identity_id: "svc-catalog-import-#{System.unique_integer([:positive])}",
          organization_id: organization_id,
          mission_id: mission_id,
          display_name: "Catalog import pipeline",
          capabilities: [:mission_admin]
        }),
        %Cadence.Platform.Auth.Contracts.Scope{
          actor_kind: :user,
          organization_id: organization_id,
          user: %Cadence.Platform.Accounts.Contracts.User{user_id: "user-service-issuer"}
        }
      )

    path = Path.join(tmp_dir, file_name)
    File.write!(path, yaml)

    import_conn =
      conn
      |> authorize(api_token)
      |> post("/api/v1/missions/#{mission_id}/catalog/imports", %{
        "name" => "API catalog",
        "file" => %Plug.Upload{path: path, filename: file_name, content_type: "application/yaml"}
      })

    assert %{"data" => %{"import_run_id" => import_run_id}} = json_response(import_conn, 202)
    assert [claimed_job] = Jobs.claim_jobs(1)

    assert {:ok, _completed_job} =
             JobRunner.run_job(RootComposition.job_runner(), claimed_job.job_id)

    assert {:ok, %{result_document: result_document}} =
             Catalog.fetch_import_run(organization_id, mission_id, import_run_id)

    {import_run_id, result_document}
  end

  defp assert_console_reads(organization_id, mission_id) do
    org = %Organization{organization_id: organization_id}
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org)

    from = DateTime.utc_now() |> DateTime.add(-3_600) |> DateTime.to_iso8601()
    to = DateTime.utc_now() |> DateTime.add(3_600) |> DateTime.to_iso8601()

    history_path =
      "/api/v1/missions/#{mission_id}/telemetry/points/THERM.temperature_c/history" <>
        "?from=#{URI.encode_www_form(from)}&to=#{URI.encode_www_form(to)}"

    # Both ingested samples (the packet and the frame) decode to 12.5.
    assert %{"data" => %{"point_id" => "THERM.temperature_c", "buckets" => buckets}} =
             user |> TestFixtures.member_conn() |> get(history_path) |> json_response(200)

    assert buckets |> Enum.map(& &1["count"]) |> Enum.sum() == 2
    assert Enum.all?(buckets, &(&1["min"] == 12.5 and &1["max"] == 12.5))
  end

  test "authenticated mission API activates an imported Mission Model and ingests dev space packets",
       %{
         conn: conn,
         tmp_dir: tmp_dir
       } do
    %{conn: conn, organization_id: organization_id, mission_id: mission_id} =
      bootstrap(conn)

    yaml = """
    version: "1.0.0"

    packets:
      - name: THERM
        apid: 42
        items:
          - name: temperature_c
            bit_offset: 0
            bit_size: 32
            data_type: float
            endianness: big
          - name: heater_enabled
            bit_offset: 32
            bit_size: 1
            data_type: bool

    commands:
      - name: NOOP
        opcode: 0x01
    """

    {import_run_id,
     %{"mission_model" => %{"revision_id" => mission_model_revision_id}} = result_document} =
      import_catalog!(conn, tmp_dir, organization_id, mission_id, "mission-alpha-dev.yaml", yaml)

    assert {:ok, plans} =
             MissionModels.fetch_runtime_plans(
               organization_id,
               mission_id,
               mission_model_revision_id
             )

    assert {:ok, [packet_definition]} =
             MissionModelPlanDecoder.telemetry_packet_definitions(plans)

    assert packet_definition.packet_name == "THERM"
    assert packet_definition.apid == 42

    binding_set_id = "mission-model-import:" <> import_run_id
    binding_set_version = 1
    capability_instance_id = "telemetry:" <> packet_definition.packet_definition_id

    binding_set =
      BindingSet.new(%{
        organization_id: organization_id,
        mission_id: mission_id,
        binding_set_id: binding_set_id,
        version: binding_set_version,
        capability_instances: [
          CapabilityInstance.new(%{
            capability_instance_id: capability_instance_id,
            family_key: :definition_bound_telemetry,
            target_scope: :mission,
            runtime_configuration: packet_definition
          })
        ],
        rules: [
          BindingRule.new(%{
            binding_rule_id: "route:" <> packet_definition.packet_definition_id,
            capability_instance_id: capability_instance_id,
            selector: %{
              scope: %{target_scope: :mission},
              match: %{packet_kind: :space_packet, apid: packet_definition.apid}
            },
            priority: 100,
            fanout_mode: :exclusive
          })
        ]
      })

    activated_model =
      Cadence.MissionModelFixtures.activate_imported_model!(
        organization_id,
        mission_id,
        result_document,
        binding_set: binding_set,
        reconcile?: true
      )

    assert activated_model.revision_id == mission_model_revision_id

    assert_dev_telemetry_ingress(
      organization_id,
      mission_id,
      binding_set_id,
      binding_set_version
    )
  end
end
