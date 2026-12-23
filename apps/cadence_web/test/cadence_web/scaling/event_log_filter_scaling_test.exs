defmodule CadenceWeb.Scaling.EventLogFilterScalingTest do
  @moduledoc """
  R87 (QA-4503): a `raw_kind=` prefix and a `severity_at_least=` floor are part of each store's read,
  so a page whose matches are rare is one round, however many non-matching events sit in front of
  them. A world is a mission with `history` newer events that do not match and three older that do
  (4 vs 40, limit 3: ten rounds of three rows to get past the 40 before the fix).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.OperationalEvents.EventRow
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @limit 3

  setup_all do
    %{history: Scaling.worlds(&world/1)}
  end

  defp world(history) do
    world = ScalingWorlds.mission(spacecraft: 2)
    org = world.org.organization_id
    mission = world.mission.mission_id
    now = DateTime.utc_now()
    craft = hd(world.spacecraft).spacecraft_id

    scope = %{org: org, mission: mission, now: now, craft: craft}

    # Newer, not selected: an `info` provider audit. Older, selected: critical transport events.
    others =
      for i <- 1..history,
          do: row(scope, {"other", i, 60 + i}, {:provider_audit_recorded, :security, :info})

    wanted =
      for i <- 1..3,
          do: row(scope, {"wanted", i, 600 + i}, {:transport_event_handled, :comms, :critical})

    {_, nil} = Repo.insert_all(EventRow, others ++ wanted)
    world
  end

  defp row(scope, {tag, i, ago}, {kind, category, severity}) do
    %{org: org, mission: mission, now: now, craft: craft} = scope

    %{
      Event.new(%{
        event_id: "r87-#{tag}-#{mission}-#{i}",
        organization_id: org,
        mission_id: mission,
        occurred_at: DateTime.add(now, -ago),
        category: category,
        kind: kind,
        severity: severity,
        scope: %{spacecraft_id: craft}
      })
      | organization_id: org
    }
    |> EventRow.insert_attrs(now)
  end

  for {name, query} <- [
        {"raw_kind=transport_*", "&raw_kind=transport_*"},
        {"raw_kind=transport_*,command_released", "&raw_kind=transport_*,command_released"},
        {"severity_at_least=critical", "&severity_at_least=critical"}
      ] do
    test "GET /events #{name} is one round whatever precedes the matches", ctx do
      Scaling.assert_scales(
        ctx.history,
        [
          endpoint: "GET /events #{unquote(name)} [limit=#{@limit}]",
          quantity: :history,
          class: :constant
        ],
        fn world ->
          conn = get(world.conn, "#{world.base}/events?limit=#{@limit}#{unquote(query)}")
          assert conn.status == 200, "answered #{conn.status}"
          assert length(json_response(conn, 200)["data"]["events"]) == 3
          conn
        end
      )
    end
  end
end
