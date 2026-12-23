defmodule Cadence.Workspace.FleetStatus.PageTest do
  use ExUnit.Case, async: true

  alias Cadence.Workspace.FleetStatus.Page

  test "states are listed worst first and each has a rank" do
    assert Page.states() == [:critical, :caution, :stale, :never_heard, :nominal]
    assert Enum.map(Page.states(), &Page.rank/1) == [0, 1, 2, 3, 4]
  end

  test "a cursor round-trips its key, with or without a SCID" do
    for key <- [{0, 3, 12, "sc-1"}, {4, 0, nil, "sc-2"}] do
      assert {:ok, ^key} = key |> Page.encode() |> Page.decode()
    end

    assert {:ok, nil} = Page.decode(nil)
  end

  test "a cursor it did not make is refused" do
    assert {:error, :invalid_cursor} = Page.decode("nope")

    assert {:error, :invalid_cursor} =
             Page.decode(Base.url_encode64("[9,1,1,\"x\"]", padding: false))

    assert {:error, :invalid_cursor} =
             Page.decode(Base.url_encode64("[1,-1,1,\"x\"]", padding: false))

    assert {:error, :invalid_cursor} = Page.decode(String.duplicate("a", 2_000))
  end
end
