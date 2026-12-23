# The fleet context the aged build needs: ids only the seeded stack knows (spacecraft, stations, people,
# the command catalog, telemetry points). Reads Postgres (psql, read-only) and the REST API.
# Usage (from the repo root, stack up): MIX_INSTALL_DIR=var/stack/mix-install mise exec -- elixir dev/aged/context.exs OUT.json
Mix.install([:req, :jason])
Code.require_file("../seed/rest_client.exs", __DIR__)

defmodule AgedContext do
  @moduledoc false
  @packets ~w(HK THERM EPS ADCS COMM PAYLOAD)

  def run([out]) do
    root = Path.expand("../..", __DIR__)

    [org, mission] =
      root |> Path.join("var/stack/seed.ids") |> File.read!() |> String.split("\n", trim: true)

    db = System.fetch_env!("CADENCE_DEV_DATABASE")
    base = System.fetch_env!("BASE_URL")

    {client, _} =
      EarendilRestClient.sign_in(
        base,
        System.fetch_env!("CADENCE_ADMIN_EMAIL"),
        System.fetch_env!("CADENCE_ADMIN_PASSWORD")
      )

    {client, _} = EarendilRestClient.select_organization(client, org)
    {client, catalog} = EarendilRestClient.request!(client, :get, "/missions/#{mission}/commands")
    _ = client

    sql = fn query ->
      {out, 0} = System.cmd("psql", ["-h", "localhost", "-d", db, "-Atc", query])
      out |> String.trim() |> Jason.decode!()
    end

    context = %{
      "organization_id" => org,
      "mission_id" => mission,
      "mission_model_revision_id" => catalog["revision_id"],
      "runtime_plan_id" => catalog["plan_id"],
      "data_source_id" => "managed_questdb_primary",
      "binding_id" => "default_flight_telemetry",
      "spacecraft" =>
        sql.("""
        select json_agg(json_build_object('id', spacecraft_id, 'scid', scid, 'name', display_name,
          'endpoint', source_endpoint_id) order by scid)
        from fleet.mission_source_endpoints where mission_id = '#{mission}'
        """),
      "stations" =>
        sql.("""
        select json_agg(json_build_object('id', s.ground_station_id, 'code', s.code, 'name', s.display_name,
          'transport_id', t.transport_id, 'transport_version', t.version,
          'profile_id', p.provider_profile_id, 'provider_id', p.metadata->'value'->>'mission_provider_id') order by s.code)
        from ground_network.ground_stations s
        join ground_network.contact_provider_profiles p
          on p.mission_id = s.mission_id and p.metadata->'value'->'service_profile_ref'->>'id' like '%downlink'
         and p.metadata->'value'->>'display_name' = split_part(s.display_name, ' (', 1) || ' S-band downlink'
        join ground_network.comms_transports t
          on t.mission_id = s.mission_id and t.display_name = p.metadata->'value'->>'display_name'
        where s.mission_id = '#{mission}'
        """),
      "provider_account_id" =>
        sql.(
          "select to_json(provider_account_id) from ground_network.provider_accounts order by inserted_at limit 1"
        ),
      "provider_account_version" =>
        sql.(
          "select to_json(active_version) from ground_network.provider_accounts order by inserted_at limit 1"
        ),
      "planning_policy" =>
        sql.(
          "select json_build_object('id', fleet_planning_policy_id, 'version', version) from contact_planning.fleet_planning_policy_versions where mission_id = '#{mission}' order by version desc limit 1"
        ),
      "operators" =>
        sql.("""
        select json_agg(json_build_object('id', user_id, 'name', display_name) order by user_id)
        from platform.users where display_name in ('QA Operator', 'QA Second Operator', 'QA Org Admin')
        """),
      "packets" =>
        sql.("""
        select json_agg(json_build_object('id', packet_definition_id, 'name', packet_name, 'apid', apid,
          'version', version)) from models.governed_packet_definitions where mission_id = '#{mission}'
        and packet_name in (#{Enum.map_join(@packets, ",", &"'#{&1}'")})
        """),
      "commands" =>
        for(
          c <- catalog["commands"],
          c["name"] in ~w(NOOP RESET_COUNTERS SET_MODE),
          do: Map.take(c, ~w(id name display_name significance critical hazardous))
        ),
      "points" =>
        sql.("""
        select json_agg(json_build_object('id', d.packet_name || '.' || f.name, 'name', f.name, 'packet', d.packet_name,
          'packet_definition_id', d.packet_definition_id, 'version', d.version, 'parameter_id', f.parameter_id,
          'data_type', f.data_type, 'unit', f.engineering_unit) order by d.apid, f.id)
        from models.governed_packet_definition_fields f
        join models.governed_packet_definitions d on d.id = f.packet_definition_row_id
        where d.mission_id = '#{mission}' and d.packet_name in (#{Enum.map_join(@packets, ",", &"'#{&1}'")})
        """)
    }

    File.write!(out, Jason.encode!(context, pretty: true))

    IO.puts(
      "context: #{length(context["spacecraft"])} spacecraft, #{length(context["stations"])} stations, #{length(context["points"])} points -> #{out}"
    )
  end
end

AgedContext.run(System.argv())
