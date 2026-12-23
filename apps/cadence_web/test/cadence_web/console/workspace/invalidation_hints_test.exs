defmodule CadenceWeb.Console.Workspace.InvalidationHintsTest do
  use ExUnit.Case, async: true

  alias CadenceWeb.Console.Workspace.InvalidationHints, as: Hints

  defp ids(count, prefix \\ "sc"), do: for(n <- 1..count, do: "#{prefix}-#{n}")

  test "an unscoped resource has resources and no scope" do
    payload = Hints.new() |> Hints.add("alarms", :all) |> Hints.payload()

    assert payload == %{resources: ["alarms"], scopes: %{}}
  end

  test "scopes of one resource merge by union, sorted" do
    payload =
      Hints.new()
      |> Hints.add("telemetry", {:ids, ["sc-2", "sc-1"]})
      |> Hints.add("telemetry", {:ids, ["sc-3", "sc-1"]})
      |> Hints.add("commanding", {:ids, ["cg-9"]})
      |> Hints.payload()

    assert payload == %{
             resources: ["commanding", "telemetry"],
             scopes: %{
               "telemetry" => %{"spacecraft_ids" => ["sc-1", "sc-2", "sc-3"]},
               "commanding" => %{"command_group_ids" => ["cg-9"]}
             }
           }
  end

  test "an unscoped hint absorbs the scopes, before or after them" do
    first = Hints.new() |> Hints.add("telemetry", :all) |> Hints.add("telemetry", {:ids, ["a"]})
    last = Hints.new() |> Hints.add("telemetry", {:ids, ["a"]}) |> Hints.add("telemetry", :all)

    for pending <- [first, last] do
      assert %{resources: ["telemetry"], scopes: scopes} = Hints.payload(pending)
      assert scopes == %{}
    end
  end

  test "a union of more than 50 ids is unscoped; exactly 50 is not" do
    fifty = Hints.new() |> Hints.add("telemetry", {:ids, ids(50)})
    assert %{scopes: %{"telemetry" => %{"spacecraft_ids" => listed}}} = Hints.payload(fifty)
    assert length(listed) == 50

    over = Hints.add(fifty, "telemetry", {:ids, ["one-more"]})
    assert %{resources: ["telemetry"], scopes: scopes} = Hints.payload(over)
    assert scopes == %{}

    # Once unscoped in the window it stays so.
    assert %{scopes: scopes} = over |> Hints.add("telemetry", {:ids, ["a"]}) |> Hints.payload()
    assert scopes == %{}
  end

  test "only telemetry and commanding carry a scope; an empty scope is unscoped" do
    payload =
      Hints.new()
      |> Hints.add("contacts", {:ids, ["x"]})
      |> Hints.add("telemetry", {:ids, []})
      |> Hints.payload()

    assert payload == %{resources: ["contacts", "telemetry"], scopes: %{}}
  end
end
