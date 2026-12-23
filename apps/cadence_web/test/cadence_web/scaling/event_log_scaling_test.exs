defmodule CadenceWeb.Scaling.EventLogScalingTest do
  @moduledoc """
  R45 (QA-2311, QA-3002): a page of `GET /events` costs the page asked for, whatever the mission's
  history. A world is four spacecraft and `history` events of each console kind in each store (the
  operational events and the mission-events projection), 4 vs 40, all inside the default window.
  The page is filtered by console kind or by spacecraft, with page 2 read from the cursor: the same
  statements, rows independent of history (the sweep holds the unfiltered page and the fleet).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Contribution.MissionEvents.Entry
  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.OperationalEvents.EventRow
  alias Cadence.Platform.Repo
  alias Cadence.Workspace.MissionEvents.Projection
  alias CadenceWeb.ScalingWorlds

  @limit 3

  setup_all do
    %{history: Scaling.worlds(&world/1)}
  end

  # {operational kind, category}: data, contact, operator, contact (transport).
  @operational [
    {:source_health_degraded, :data_source},
    {:scheduled_contact_canceled, :contact},
    {:provider_audit_recorded, :security},
    {:transport_event_handled, :comms}
  ]

  # {kind, source record kind, category}: limit and command, written by their own projections.
  @projected [
    {:limit_violation, :limit_event, :health},
    {:command_released, :managed_action_request, :operations}
  ]

  defp world(history) do
    world = ScalingWorlds.mission(spacecraft: 4)
    org = world.org.organization_id
    mission = world.mission.mission_id
    now = DateTime.utc_now()
    craft = Enum.map(world.spacecraft, & &1.spacecraft_id)

    rows =
      for {{kind, category}, k} <- Enum.with_index(@operational),
          i <- 1..history do
        %{
          Event.new(%{
            event_id: "scaling-op-#{mission}-#{k}-#{i}",
            organization_id: org,
            mission_id: mission,
            occurred_at: DateTime.add(now, -(60 + i * 4 + k)),
            category: category,
            kind: kind,
            severity: :info,
            scope: %{spacecraft_id: Enum.at(craft, rem(i, 4))}
          })
          | organization_id: org
        }
        |> EventRow.insert_attrs(now)
      end

    {_, nil} = Repo.insert_all(EventRow, rows)

    entries =
      for {{kind, srk, category}, k} <- Enum.with_index(@projected), i <- 1..history do
        Entry.new(%{
          mission_event_id: "scaling-projected-#{mission}-#{k}-#{i}",
          mission_id: mission,
          occurred_at: DateTime.add(now, -(61 + i * 4 + k)),
          category: category,
          kind: kind,
          severity: :info,
          title: "Event",
          source_record_kind: srk,
          source_record_id: "scaling-#{mission}-#{k}-#{i}",
          spacecraft_id: Enum.at(craft, rem(i, 4))
        })
      end

    {:ok, _count} = Projection.persist_entries(Repo, entries)
    world
  end

  defp page(world, query, cursor) do
    suffix = if cursor, do: "&cursor=#{URI.encode_www_form(cursor)}", else: ""
    conn = get(world.conn, "#{world.base}/events?limit=#{@limit}#{query}#{suffix}")
    assert conn.status == 200, "answered #{conn.status}"
    conn
  end

  for {name, query} <- [
        {"unfiltered", ""},
        {"kind=data", "&kind=data"},
        {"kind=contact", "&kind=contact"},
        {"kind=operator,limit", "&kind=operator,limit"},
        {"one spacecraft", :spacecraft}
      ] do
    test "GET /events #{name} is a page whatever the history", ctx do
      query =
        case unquote(query) do
          :spacecraft -> "&spacecraft_id=#{hd(ctx.history.large.spacecraft).spacecraft_id}"
          query -> query
        end

      Scaling.assert_scales(
        ctx.history,
        [
          endpoint: "GET /events #{unquote(name)} [limit=#{@limit}]",
          quantity: :history,
          class: :page,
          limit: @limit,
          page2: fn world ->
            cursor =
              world
              |> page(spacecraft_query(world, query), nil)
              |> Map.fetch!(:resp_body)
              |> Phoenix.json_library().decode!()
              |> get_in(["meta", "next_cursor"])

            assert cursor, "page 1 of the large world has a page 2"
            page(world, spacecraft_query(world, query), cursor)
          end
        ],
        fn world ->
          conn = page(world, spacecraft_query(world, query), nil)
          assert length(json_response(conn, 200)["data"]["events"]) == @limit
          conn
        end
      )
    end
  end

  # The spacecraft of the world being measured (each world has its own).
  defp spacecraft_query(world, "&spacecraft_id=" <> _),
    do: "&spacecraft_id=#{hd(world.spacecraft).spacecraft_id}"

  defp spacecraft_query(_world, query), do: query
end
