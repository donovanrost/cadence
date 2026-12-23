defmodule CadenceWeb.Scaling.FleetReadsScalingTest do
  @moduledoc """
  R50a: what a console screen asks of the fleet does not grow with it, except the one read that
  draws every spacecraft. At 12 and 40 spacecraft (above the page asked for, DEC-R61-3):

  - `GET /fleet?limit=10` has the same rows and the same bytes (the envelope's digits aside);
  - `GET /fleet/layout` is `:output`: a row per spacecraft, each a fraction of a full row (R66 added the profile, last heard and worst point);
  - `matched_counts` (the counts under a filter, R66) is a fixed-size object: a filtered page has
    the same bytes at both sizes, and its counts are those of the rows the filter keeps.
  """
  use CadenceWeb.ScalingCase, async: false

  alias CadenceWeb.ScalingWorlds

  @page 10
  # The counts and the ids' digits differ between sizes; nothing else may.
  @bytes_allowance 40
  # What one layout row may cost in this world (profile, last heard and worst point included).
  @layout_row_bytes 240

  setup_all do
    %{fleet: Scaling.worlds(&ScalingWorlds.mission(spacecraft: &1), sizes: {12, 40})}
  end

  defp read(world, path) do
    conn = get(world.conn, world.base <> path)
    assert conn.status == 200
    {conn.resp_body, Phoenix.json_library().decode!(conn.resp_body)["data"]}
  end

  test "GET /fleet?limit=10 has the same rows and bytes at 12 and at 40 spacecraft", ctx do
    {small_body, small} = read(ctx.fleet.small, "/fleet?limit=#{@page}")
    {large_body, large} = read(ctx.fleet.large, "/fleet?limit=#{@page}")

    assert length(small["spacecraft"]) == @page
    assert length(large["spacecraft"]) == @page
    assert small["counts"]["total"] == 12
    assert large["counts"]["total"] == 40
    assert large["matched"] == 40

    assert abs(byte_size(large_body) - byte_size(small_body)) <= @bytes_allowance,
           "#{byte_size(small_body)} bytes at 12, #{byte_size(large_body)} at 40"
  end

  test "a filtered page has the same bytes and counts only what the filter keeps (R66)", ctx do
    {small_body, small} = read(ctx.fleet.small, "/fleet?limit=#{@page}&state=nominal,never_heard")
    {large_body, large} = read(ctx.fleet.large, "/fleet?limit=#{@page}&state=nominal,never_heard")

    assert small["matched_counts"]["total"] == small["matched"]
    assert large["matched_counts"]["total"] == large["matched"]
    assert large["matched"] > small["matched"]
    assert large["matched_counts"]["critical"] == 0
    assert map_size(small["matched_counts"]) == map_size(large["matched_counts"])

    assert abs(byte_size(large_body) - byte_size(small_body)) <= @bytes_allowance + 20,
           "#{byte_size(small_body)} bytes at 12, #{byte_size(large_body)} at 40"
  end

  test "GET /fleet/layout is a compact row per spacecraft", ctx do
    {small_body, small} = read(ctx.fleet.small, "/fleet/layout")
    {large_body, large} = read(ctx.fleet.large, "/fleet/layout")
    {full_body, _full} = read(ctx.fleet.large, "/fleet?limit=40")

    assert length(small["rows"]) == 12
    assert length(large["rows"]) == 40
    # One row's bytes, whatever the fleet.
    assert_in_delta byte_size(large_body) / 40, byte_size(small_body) / 12, 25

    # The budget (ops.md): a row is a fraction of a full row (this world's rows are nearly all null,
    # so its full row is small; a real fleet's is about 600 bytes against about 200).
    assert byte_size(large_body) / 40 < @layout_row_bytes
    assert byte_size(large_body) < byte_size(full_body) * 0.7
  end
end
