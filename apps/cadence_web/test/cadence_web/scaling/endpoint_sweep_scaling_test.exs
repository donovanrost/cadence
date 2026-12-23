defmodule CadenceWeb.Scaling.EndpointSweepScalingTest do
  @moduledoc """
  Every GET route of the console API (read from the router, `CadenceWeb.ScalingEndpoints`) at two
  fleet sizes and two history lengths (AU1). A route is run when the world owns every path
  parameter it needs (mission, organization, the first spacecraft); the rest need rows the recipe
  does not make (a command group, a pass, a plan) and are measured on the stack by
  `scripts/qa/measure/time_sweep.py` instead (`docs/qa/strategy.md`).

  `:output` is the rule for the three lists that are one row per spacecraft by design (the
  directory, the names, the fleet's layout and ids); every other route is `:constant`. A route that answers other
  than 200 in a world is listed with its reason in `ScalingEndpoints.not_exercised/0`, and the
  list is strict. Failures are registered in `CadenceWeb.Scaling` with their finding.
  """
  use CadenceWeb.ScalingCase, async: false

  alias CadenceWeb.{ScalingEndpoints, ScalingWorlds}

  @output ~w(/fleet/layout /fleet/ids)

  setup_all do
    %{
      # 12, not 4: a bounded first page (10 members per grouped issue, DEC-R61-3; 10 scope
      # options, DEC-R46-2) must be full in the small world, or the page itself reads as growth.
      spacecraft:
        Scaling.worlds(&ScalingWorlds.mission(spacecraft: &1, read_models: true), sizes: {12, 40}),
      history:
        Scaling.worlds(&ScalingWorlds.mission(spacecraft: 4, history: &1, read_models: true))
    }
  end

  @not_exercised ScalingEndpoints.not_exercised()

  # A list that takes `?limit=` is a page: it is checked as one below, at a limit under the sizes,
  # not unpaged (its default page is bigger than the worlds).
  for route <- ScalingEndpoints.covered(),
      label = ScalingEndpoints.label(route),
      short = String.replace_prefix(route.path, "/missions/:mission_id", ""),
      short not in ScalingEndpoints.paged(),
      quantity <- [:spacecraft, :history] do
    class = if short in @output and quantity == :spacecraft, do: :output, else: :constant

    if Map.has_key?(@not_exercised, short) do
      test "#{label} is not exercised (#{quantity})", ctx do
        world = ctx[unquote(quantity)].large
        conn = get(world.conn, ScalingEndpoints.request_path(world, unquote(Macro.escape(route))))

        assert conn.status != 200,
               "#{unquote(label)} now answers 200; remove it from not_exercised/0"
      end
    else
      test "#{label} scales with #{quantity}", ctx do
        route = unquote(Macro.escape(route))

        Scaling.assert_scales(
          ctx[unquote(quantity)],
          [endpoint: unquote(label), quantity: unquote(quantity), class: unquote(class)],
          fn world ->
            conn = get(world.conn, ScalingEndpoints.request_path(world, route))
            assert conn.status == 200, "#{unquote(label)} answered #{conn.status}"
            conn
          end
        )
      end
    end
  end

  @limit 5
  # Page 1 of the directory carries the summary block (four more statements), so page 2 is cheaper
  # by design: it is held to `:constant` with the limit set instead of `:page`.
  @summary_on_first_page ~w(/spacecraft)

  for route <- ScalingEndpoints.covered(),
      short = String.replace_prefix(route.path, "/missions/:mission_id", ""),
      short in ScalingEndpoints.paged(),
      quantity <- [:spacecraft, :history] do
    label = "GET #{short} [limit=#{@limit}]"
    short = short

    test "#{label} is a page whatever the #{quantity}", ctx do
      route = unquote(Macro.escape(route))
      sep = if ScalingEndpoints.query(route) == "", do: "?", else: "&"

      page = fn world, cursor ->
        suffix = if cursor, do: "&cursor=#{URI.encode_www_form(cursor)}", else: ""
        path = ScalingEndpoints.request_path(world, route) <> sep <> "limit=#{@limit}" <> suffix
        conn = get(world.conn, path)
        assert conn.status == 200, "#{unquote(label)} answered #{conn.status}"
        conn
      end

      opts =
        if unquote(short) in @summary_on_first_page do
          [class: :constant]
        else
          [
            class: :page,
            limit: @limit,
            page2: fn world ->
              first = page.(world, nil)

              cursor =
                get_in(Phoenix.json_library().decode!(first.resp_body), ["meta", "next_cursor"])

              page.(world, cursor)
            end
          ]
        end

      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: unquote(label), quantity: unquote(quantity)] ++ opts,
        fn world -> page.(world, nil) end
      )
    end
  end
end
