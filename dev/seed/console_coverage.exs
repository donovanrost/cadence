Code.require_file("rest_client.exs", __DIR__)
Code.require_file("earendil_dashboards.exs", __DIR__)

defmodule EarendilConsoleCoverage do
  @moduledoc "Stable REST fixtures for the console's dev and CI detail screens (#743)."

  import EarendilRestClient, only: [request!: 3, request!: 4]

  @widget_name "QA Battery Charge"
  @service_name "QA Console Service"
  @pending_email "qa-console-pending@example.invalid"
  @shared_dashboard "dashboard-earendil-overview"
  @playlist_name "QA Playlist"
  @requirement_rationale "QA crawl fixture"

  def seed_read_fixtures(client, organization_id, mission_id) do
    client
    |> ensure_library_widget(organization_id, mission_id)
    |> ensure_service_identity(organization_id, mission_id)
    |> ensure_pending_invitation(organization_id)
    |> ensure_dashboard_share(mission_id)
    |> ensure_dashboard_snapshot(mission_id)
    |> ensure_playlist(mission_id)
    |> ensure_contact_requirement(mission_id)
  end

  defp ensure_library_widget(client, organization_id, mission_id) do
    path = "/missions/#{mission_id}/dashboard-library"

    {client, directory} =
      request!(client, :get, path <> "?q=" <> URI.encode_www_form(@widget_name))

    existing = Enum.find(directory["items"], &(&1["name"] == @widget_name))

    definition =
      organization_id
      |> EarendilDashboardDocuments.documents(mission_id)
      |> Enum.find(&(&1.dashboard_id == "dashboard-earendil-overview"))
      |> Map.fetch!(:placements)
      |> hd()
      |> get_in([:content, :widget_def])
      |> Jason.encode!()

    if existing do
      IO.puts("  library widget #{existing["id"]}: existing")
      client
    else
      {client, created} =
        request!(client, :post, path, %{
          name: @widget_name,
          description: "Synthetic Earendil battery tile for console checks.",
          definition_json: definition,
          summary: "Seeded from the Earendil overview"
        })

      IO.puts("  library widget #{created["id"]}: created")
      client
    end
  end

  defp ensure_service_identity(client, organization_id, mission_id) do
    path = "/organizations/#{organization_id}/service-identities"
    {client, directory} = request!(client, :get, path)
    existing = Enum.find(directory["service_identities"], &(&1["name"] == @service_name))

    if existing do
      unless get_in(existing, ["mission", "id"]) == mission_id and
               existing["capabilities"] == ["mission_admin"],
             do: raise("#{@service_name} has a different scope")

      IO.puts("  service identity #{existing["id"]}: existing")
      client
    else
      {client, created} =
        request!(client, :post, path, %{
          name: @service_name,
          capabilities: ["mission_admin"],
          mission_id: mission_id
        })

      # The API returns the token once. It is deliberately discarded, never logged or persisted.
      IO.puts("  service identity #{created["service_identity"]["id"]}: created")
      client
    end
  end

  defp ensure_pending_invitation(client, organization_id) do
    path = "/organizations/#{organization_id}"
    {client, directory} = request!(client, :get, path <> "/people")

    if Enum.any?(directory["members"], &(&1["email"] == @pending_email)),
      do: raise("#{@pending_email} joined; the console fixture must stay pending")

    pending =
      Enum.find(directory["invitations"], fn invitation ->
        invitation["email"] == @pending_email and invitation["status"] == "pending"
      end)

    if pending do
      unless pending["role"] == "member", do: raise("#{@pending_email} has the wrong role")
      IO.puts("  invitation #{pending["id"]}: existing")
      client
    else
      {client, invited} =
        request!(client, :post, path <> "/invitations", %{
          email: @pending_email,
          role: "member"
        })

      IO.puts("  invitation #{invited["id"]}: pending")
      client
    end
  end

  # The crawl (`docs/how-to/run-the-crawler.md`) visits the share, snapshot and present screens, which need one of
  # each. All through REST, like every seed.
  defp ensure_dashboard_share(client, mission_id) do
    {client, settings} = dashboard_settings(client, mission_id)

    if settings["shares"]["rows"] == [] do
      {client, created} =
        request!(
          client,
          :post,
          "/missions/#{mission_id}/dashboards/#{@shared_dashboard}/shares",
          %{
            data_visibility: "with_data",
            expires_at: nil
          }
        )

      IO.puts("  dashboard share #{created["id"]}: created")
      client
    else
      IO.puts("  dashboard share #{hd(settings["shares"]["rows"])["id"]}: existing")
      client
    end
  end

  defp ensure_dashboard_snapshot(client, mission_id) do
    {client, settings} = dashboard_settings(client, mission_id)

    if settings["snapshots"]["rows"] == [] do
      to = DateTime.utc_now() |> DateTime.truncate(:second)
      from = DateTime.add(to, -3600, :second)

      {client, created} =
        request!(
          client,
          :post,
          "/missions/#{mission_id}/dashboards/#{@shared_dashboard}/snapshots",
          %{
            data_visibility: "with_data",
            runtime: %{
              from: DateTime.to_iso8601(from),
              to: DateTime.to_iso8601(to),
              spacecraft_id: nil
            }
          }
        )

      IO.puts("  dashboard snapshot #{created["id"]}: created")
      client
    else
      IO.puts("  dashboard snapshot #{hd(settings["snapshots"]["rows"])["id"]}: existing")
      client
    end
  end

  defp ensure_playlist(client, mission_id) do
    path = "/missions/#{mission_id}/dashboard-playlists"
    {client, listing} = request!(client, :get, path)

    # The dashboard import already seeds a playlist; this one only fills a mission that has none.
    if existing = List.first(listing["playlists"]) do
      IO.puts("  playlist #{existing["id"]}: existing")
      client
    else
      {client, created} =
        request!(client, :post, path, %{
          name: @playlist_name,
          description: "Synthetic playlist for console checks.",
          dwell_seconds: 30,
          wallboard_mode: false,
          dashboard_ids: [@shared_dashboard]
        })

      IO.puts("  playlist #{created["id"]}: created")
      client
    end
  end

  # One contact requirement, so the requirement detail screen has a row to open. Created from the
  # server's own schema defaults for a window starting tomorrow.
  defp ensure_contact_requirement(client, mission_id) do
    path = "/missions/#{mission_id}/contact-planning/requirements"
    {client, listing} = request!(client, :get, path)

    if existing = List.first(listing["requirements"]) do
      IO.puts("  contact requirement #{existing["id"]}: existing")
      client
    else
      {client, schema} = request!(client, :get, path <> "/schema")
      opens = DateTime.utc_now() |> DateTime.add(86_400, :second) |> Map.put(:minute, 0)
      opens = %{opens | second: 0, microsecond: {0, 0}}

      content =
        Map.merge(schema["defaults"], %{
          "spacecraft_id" => "spacecraft-earendil-001",
          "earliest_start" => DateTime.to_iso8601(opens),
          "latest_end" => DateTime.to_iso8601(DateTime.add(opens, 6 * 3600, :second)),
          "rationale" => @requirement_rationale
        })

      {client, created} =
        request!(client, :post, path, %{content: content, operation_id: "qa-crawl-requirement"})

      IO.puts("  contact requirement #{created["id"]}: created")
      client
    end
  end

  defp dashboard_settings(client, mission_id),
    do: request!(client, :get, "/missions/#{mission_id}/dashboards/#{@shared_dashboard}/settings")
end
