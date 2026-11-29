Code.require_file("rest_client.exs", __DIR__)
Code.require_file("earendil_dashboards.exs", __DIR__)

defmodule EarendilConsoleCoverage do
  @moduledoc "Stable REST fixtures for the console's dev and CI detail screens (#743)."

  import EarendilRestClient, only: [request!: 3, request!: 4]

  @widget_name "QA Battery Charge"
  @service_name "QA Console Service"
  @pending_email "qa-console-pending@example.invalid"

  def seed_read_fixtures(client, organization_id, mission_id) do
    client
    |> ensure_library_widget(organization_id, mission_id)
    |> ensure_service_identity(organization_id, mission_id)
    |> ensure_pending_invitation(organization_id)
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
end
