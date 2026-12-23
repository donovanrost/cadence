# planes:home root
defmodule Cadence.Integration.DevSeedSetBoundTest do
  @moduledoc """
  QA-12701 (R130): a stored change set holds at most `Limits.max_set_ops/0` ops, so a dev seed that
  can stage more submits a set before it is full. The seeds split by `EarendilRouteChanges.pieces/3`
  and `stage_fleet`; both take their limit from one constant that must be the product's.
  """
  use ExUnit.Case, async: true

  alias Cadence.Fleet.ChangeSets.Limits

  @dev Path.expand("../../../../../../../dev", __DIR__)

  setup_all do
    Code.require_file("seed/route_changes.exs", @dev)
    :ok
  end

  test "the seeds' set limit is the product's" do
    assert EarendilRouteChanges.set_limit() == Limits.max_set_ops()
  end

  test "ops are split so that no piece overflows a set, and none is lost" do
    limit = Limits.max_set_ops()
    ops = Enum.to_list(1..(2 * limit + 250))

    for room <- [limit, 640, 0] do
      pieces = EarendilRouteChanges.pieces(ops, room)
      assert List.flatten(pieces) == ops
      assert length(hd(pieces)) <= max(room, 0)
      assert Enum.all?(tl(pieces), &(length(&1) <= limit))
    end
  end

  test "a fleet-wide route seed at 1,000 craft is split into sets the product takes" do
    # Three routes per craft (dev/seed/earendil.exs seed_routes) at the stress size.
    ops = Enum.to_list(1..(3 * 1_000 + 20))
    pieces = EarendilRouteChanges.pieces(ops, Limits.max_set_ops())
    assert length(pieces) == 4
    assert Enum.all?(pieces, &(length(&1) <= Limits.max_set_ops()))
  end
end
