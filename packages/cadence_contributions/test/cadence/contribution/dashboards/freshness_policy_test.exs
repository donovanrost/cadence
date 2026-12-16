defmodule Cadence.Contribution.Dashboards.FreshnessPolicyTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Contribution.Dashboards.FreshnessPolicy

  test "normalize reads atom and string keys and numeric text" do
    assert FreshnessPolicy.normalize(%{stale_after_ms: 5}) == %{stale_after_ms: 5}
    assert FreshnessPolicy.normalize(%{"stale_after" => "7"}) == %{stale_after_ms: 7}
    assert FreshnessPolicy.normalize(%{stale_after: 9, other: 1}) == %{stale_after_ms: 9}
  end

  test "normalize drops invalid values and non-maps" do
    assert FreshnessPolicy.normalize(%{stale_after_ms: "soon"}) == %{}
    assert FreshnessPolicy.normalize(%{stale_after_ms: 1.5}) == %{}
    assert FreshnessPolicy.normalize(nil) == %{}
    assert FreshnessPolicy.normalize("x") == %{}
  end

  test "resolve merges policies and takes the smaller stale_after_ms" do
    assert FreshnessPolicy.resolve([nil, %{stale_after_ms: 30}, %{"stale_after" => "10"}, %{}]) ==
             %{stale_after_ms: 10}

    assert FreshnessPolicy.resolve([]) == %{}
  end
end
