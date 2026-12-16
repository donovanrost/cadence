defmodule Cadence.Workspace.Readiness.QueueSourceTest do
  use ExUnit.Case, async: true

  alias Cadence.Workspace.Readiness.QueueSource

  defp finding(id, severity, count) do
    %{id: id, area: :stations, severity: severity, cause: :c, affected_count: count}
  end

  test "blocker and not_set_up findings are P3 setup issues; optional ones are not" do
    issues =
      QueueSource.build([
        finding("stations.no_ground_stations", :not_set_up, 0),
        finding("fleet.spacecraft_missing_scid", :blocker, 3),
        finding("apps.app_not_installed:dashboards", :optional, 0)
      ])

    assert [
             %{id: "setup:stations.no_ground_stations", priority: 3, state: :off, count: 0},
             %{id: "setup:fleet.spacecraft_missing_scid", priority: 3, count: 3}
           ] = issues

    assert [%{fields: %{finding: %{id: "stations.no_ground_stations"}}} | _] = issues
  end
end
