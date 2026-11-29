Code.require_file("rest_client.exs", __DIR__)
Code.require_file("earendil_dashboards.exs", __DIR__)

defmodule EarendilConsoleCoverage do
  @moduledoc "Stable REST fixtures for the console's dev and CI detail screens (#743)."

  import EarendilRestClient, only: [request!: 3, request!: 4]

  @widget_name "QA Battery Charge"
  @service_name "QA Console Service"
  @pending_email "qa-console-pending@example.invalid"
  @review_operation "seed-743-review"
  @approved_operation "seed-743-approved"
  @booking_note "Synthetic command review fixture (#743)"

  def seed_read_fixtures(client, organization_id, mission_id) do
    client
    |> ensure_library_widget(organization_id, mission_id)
    |> ensure_service_identity(organization_id, mission_id)
    |> ensure_pending_invitation(organization_id)
  end

  def seed_command_groups(client, approver, mission_id, count) do
    base = "/missions/#{mission_id}"

    spacecraft_id =
      "spacecraft-earendil-#{count |> Integer.to_string() |> String.pad_leading(3, "0")}"

    {client, pending} = group_by_operation(client, base, @review_operation)
    {client, approved} = group_by_operation(client, base, @approved_operation)

    unless is_nil(pending) or pending["state"] == "approval_pending",
      do: raise("#{@review_operation} is not awaiting review: #{inspect(pending)}")

    client = ensure_missing_groups(client, base, spacecraft_id, pending, approved)

    {client, pending} = group_by_operation(client, base, @review_operation)
    {client, approved} = group_by_operation(client, base, @approved_operation)
    unless pending && pending["state"] == "approval_pending", do: raise("review group is missing")
    unless approved, do: raise("approved group is missing")

    approved = approve_group(approver, base, approved)

    unless approved["state"] == "queued", do: raise("approved group is not armed")
    IO.puts("  command groups #{pending["id"]}: awaiting review, #{approved["id"]}: armed")
    client
  end

  defp ensure_missing_groups(client, _base, _spacecraft_id, pending, approved)
       when not is_nil(pending) and not is_nil(approved),
       do: client

  defp ensure_missing_groups(client, base, spacecraft_id, pending, approved) do
    {client, booking} = ensure_uplink_booking(client, base, spacecraft_id)
    {client, commands} = request!(client, :get, base <> "/commands?limit=500")

    command =
      Enum.find(commands["commands"], &(&1["name"] == "REBOOT" and &1["hazardous"])) ||
        raise("active command catalog has no hazardous REBOOT command")

    client =
      if pending do
        client
      else
        submit_group(
          client,
          base,
          spacecraft_id,
          command["id"],
          booking,
          @review_operation,
          "QA command awaiting review"
        )
        |> elem(0)
      end

    if approved do
      client
    else
      submit_group(
        client,
        base,
        spacecraft_id,
        command["id"],
        booking,
        @approved_operation,
        "QA command approved"
      )
      |> elem(0)
    end
  end

  defp approve_group(approver, base, %{"state" => "approval_pending"} = approved) do
    {approver, detail} = request!(approver, :get, base <> "/command-groups/#{approved["id"]}")

    {_, decision} =
      request!(approver, :post, base <> "/command-groups/#{approved["id"]}/decision", %{
        kind: "go",
        expected_review: detail["review_token"]
      })

    decision
  end

  defp approve_group(_approver, _base, approved), do: approved

  defp group_by_operation(client, base, operation_id) do
    path = base <> "/command-groups?operation_id=" <> URI.encode_www_form(operation_id)
    {client, listing} = request!(client, :get, path)

    case listing["groups"] do
      [] -> {client, nil}
      [group] -> {client, group}
      other -> raise("#{operation_id} matched #{length(other)} command groups")
    end
  end

  defp submit_group(client, base, spacecraft_id, command_id, booking, operation_id, title) do
    draft = %{
      title: title,
      log_entry: "Synthetic dev/CI command review fixture (#743).",
      targets: [%{spacecraft_id: spacecraft_id, source_endpoint_id: nil}],
      commands: [%{command_id: command_id, argument_values_json: "{}"}],
      not_before: booking["starts_at"],
      expires_at: booking["ends_at"],
      priority: 3
    }

    {client, preflight} = request!(client, :post, base <> "/command-groups/preflight", draft)

    unless preflight["valid"] && preflight["second_go_required"],
      do: raise("#{operation_id} preflight refused: #{inspect(preflight["checks"])}")

    holds = Enum.filter(preflight["checks"], &(&1["result"] == "hold"))
    hard = Enum.reject(holds, &(&1["ackable"] == true))
    unless hard == [], do: raise("#{operation_id} has hard holds: #{inspect(hard)}")

    acks =
      Enum.map(holds, fn hold ->
        %{key: hold["key"], hold_basis: hold["hold_basis"], note: "Reviewed for QA fixture."}
      end)

    {client, group} =
      request!(
        client,
        :post,
        base <> "/command-groups",
        Map.merge(draft, %{
          preflight_digest: preflight["digest"],
          operation_id: operation_id,
          acknowledged_holds: acks
        })
      )

    unless group["state"] == "approval_pending",
      do: raise("#{operation_id} skipped second-person review")

    {client, group}
  end

  defp ensure_uplink_booking(client, base, spacecraft_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    from = DateTime.add(now, 30 * 60) |> DateTime.to_iso8601()
    to = DateTime.add(now, 7 * 24 * 60 * 60) |> DateTime.to_iso8601()

    query =
      "?from=#{URI.encode_www_form(from)}&to=#{URI.encode_www_form(to)}" <>
        "&spacecraft_id=#{URI.encode_www_form(spacecraft_id)}&limit=500"

    path = base <> "/passes" <> query
    {client, existing} = request!(client, :get, path)

    confirmed =
      Enum.find(existing["passes"], fn pass ->
        pass["uplink_confirmed"] == true and pass["state"] in ~w(confirmed active)
      end)

    requested =
      Enum.find(existing["passes"], fn pass ->
        get_in(pass, ["off_plan", "note"]) == @booking_note and
          pass["state"] in ~w(requesting pending)
      end)

    cond do
      confirmed ->
        {client, confirmed}

      requested ->
        await_confirmed(client, path, requested["id"], 40)

      true ->
        book_next_uplink(client, base, spacecraft_id, from, to, path)
    end
  end

  defp book_next_uplink(client, base, spacecraft_id, from, to, passes_path) do
    {client, search} =
      request!(client, :post, base <> "/single-bookings/search", %{
        spacecraft_id: spacecraft_id,
        from: from,
        to: to,
        direction: "uplink"
      })

    offer =
      search["offers"]
      |> Enum.filter(fn offer ->
        offer["uplink_capable"] == true and offer["availability"] == "available" and
          is_nil(offer["overlaps"])
      end)
      |> Enum.min_by(& &1["starts_at"], fn -> nil end)

    unless offer,
      do: raise("no uplink offer for #{spacecraft_id}: #{inspect(search["not_ready"])}")

    {client, booking} =
      request!(client, :post, base <> "/single-bookings", %{
        token: offer["token"],
        note: @booking_note
      })

    unless booking["outcome"] in ~w(requested confirmed),
      do: raise("uplink booking refused: #{inspect(booking)}")

    await_confirmed(client, passes_path, booking["reservation_id"], 40)
  end

  defp await_confirmed(_client, _path, id, 0),
    do: raise("uplink booking #{id} was not confirmed within 10 seconds")

  defp await_confirmed(client, path, id, attempts) do
    {client, listing} = request!(client, :get, path)
    pass = Enum.find(listing["passes"], &(&1["id"] == id))

    cond do
      pass && pass["state"] in ~w(confirmed active) && pass["uplink_confirmed"] == true ->
        {client, pass}

      pass && pass["state"] in ~w(rejected canceled failed) ->
        raise("uplink booking #{id} ended as #{pass["state"]}")

      true ->
        Process.sleep(250)
        await_confirmed(client, path, id, attempts - 1)
    end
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
