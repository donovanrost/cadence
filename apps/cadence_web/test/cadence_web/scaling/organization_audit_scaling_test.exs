defmodule CadenceWeb.Scaling.OrganizationAuditScalingTest do
  @moduledoc """
  The organization audit is a read: after its freshness bound passes, `GET /audit` does not
  collect every mission's sources or write the projection inside the request (R88: QA-2312).
  The test environment's bound is 0, so every read here is one "after the bound".
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Platform.Missions
  alias Cadence.Workspace.OrganizationAudit.Refresher
  alias CadenceWeb.ScalingAuditWorlds

  setup_all do
    orgs = Scaling.worlds(&ScalingAuditWorlds.organization/1, sizes: {2, 20})
    for world <- [orgs.small, orgs.large], do: Refresher.refresh_now(world.org.organization_id)
    %{orgs: orgs}
  end

  test "GET /organizations/:id/audit scales with missions", ctx do
    Scaling.assert_scales(
      ctx.orgs,
      [endpoint: "GET /organizations/:id/audit", quantity: :missions],
      &audit/1
    )
  end

  test "GET /organizations/:id/audit writes nothing", ctx do
    for world <- [ctx.orgs.small, ctx.orgs.large] do
      _first = audit(world)
      %{private: %{cadence_request_cost: cost}} = audit(world)

      writes =
        for {sql, _runs} <- cost.statements,
            String.match?(sql, ~r/\b(insert|update|delete)\b|advisory/i),
            do: sql

      assert cost.queries > 0
      assert writes == []
    end
  end

  # The build's reads: every source answers for all the missions at once (QA-8801: 57 statements
  # at 2 missions and 399 at 20 before R108a). `:output`: the mission list is one row per mission.
  test "building the projection scales with missions", ctx do
    Scaling.assert_scales(
      ctx.orgs,
      [endpoint: "BUILD organization audit", quantity: :missions, class: :output],
      fn world -> Scaling.block(fn -> Refresher.refresh_now(world.org.organization_id) end) end
    )
  end

  # Each mission source (R108a: Fleet's two and Workspace's three; R108b: Commanding, Telemetry,
  # ContactPlanning's two, Contacts, DataConnections) is flat on its own.
  for source <- [
        Cadence.Fleet.AuditSources.RevisionEvents,
        Cadence.Fleet.AuditSources.ModelEvents,
        Cadence.Workspace.OrganizationAudit.SettingsEvents,
        Cadence.Workspace.OrganizationAudit.DashboardEvents,
        Cadence.Workspace.OrganizationAudit.DashboardConfigEvents,
        Cadence.Commanding.AuditSources.CommandEvents,
        Cadence.Telemetry.AuditSources.AlarmEvents,
        Cadence.ContactPlanning.AuditSources.PlanEvents,
        Cadence.ContactPlanning.AuditSources.PolicyEvents,
        Cadence.Contacts.AuditSources.ContactEvents,
        Cadence.DataConnections.AuditSources.DataSourceEvents
      ] do
    test "#{inspect(source)} reads all the missions in a fixed number of statements", ctx do
      source = unquote(source)

      Scaling.assert_scales(
        ctx.orgs,
        [endpoint: "SOURCE #{inspect(source)}", quantity: :missions, class: :output],
        fn world ->
          org = world.org.organization_id

          ids =
            for mission <- Missions.list_missions(org), do: mission.mission_id

          Scaling.block(fn -> source.entries_since(org, {:missions, ids}, nil) end)
        end
      )
    end
  end

  # Its writes are: one lock, chunked upserts and one build row, whatever the missions.
  test "building the projection writes in one transaction whatever the missions", ctx do
    for world <- [ctx.orgs.small, ctx.orgs.large] do
      cost = Scaling.block(fn -> Refresher.refresh_now(world.org.organization_id) end)

      writes =
        for {sql, runs} <- cost.statements,
            String.match?(sql, ~r/\b(insert|delete)\b|advisory/i),
            do: {sql |> String.split(" ") |> Enum.take(3) |> Enum.join(" "), runs}

      assert Enum.sum(Enum.map(writes, &elem(&1, 1))) == 3
    end
  end

  test "a GET of a never-built organization answers at once with built_at null" do
    org = ScalingAuditWorlds.organization(1)
    body = json_response(audit(org), 200)
    assert body["data"]["built_at"] == nil
    assert body["data"]["events"] == []
    Refresher.refresh_now(org.org.organization_id)
    assert json_response(audit(org), 200)["data"]["built_at"] =~ "Z"
  end

  defp audit(world), do: get(world.conn, world.base <> "/audit?limit=2")
end
