defmodule CadenceWeb.Console.Workspace.DashboardLoadOnceTest do
  @moduledoc """
  QA-4601: showing a dashboard resolves it once and reads its summary once. A dashboard that was
  never made current is resolved from its latest version, for authors, without first trying (and
  failing) the published view.
  """
  use CadenceWeb.ConnCase, async: false

  import CadenceWeb.OpsDashboardPageTestSupport

  alias CadenceWeb.TestFixtures

  setup do: dashboard_page_setup()

  # The statements the request ran in this process, as SQL.
  defp statements(request) do
    handler = {__MODULE__, make_ref()}
    owner = self()

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == owner, do: send(owner, {:sql, metadata.query})
      end,
      nil
    )

    try do
      result = request.()
      {result, drain([])}
    after
      :telemetry.detach(handler)
    end
  end

  defp drain(acc) do
    receive do
      {:sql, sql} -> drain([sql | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp show(c) do
    c.user
    |> TestFixtures.member_conn()
    |> get("/api/v1/missions/#{c.mission.mission_id}/dashboards/#{c.document.dashboard_id}")
  end

  test "an author's load of a never-current dashboard reads the summary and the document once",
       c do
    {conn, sql} = statements(fn -> show(c) end)

    assert json_response(conn, 200)["data"]["can_edit"]

    # One row read for the summary and one for the document to resolve.
    assert Enum.count(sql, &String.starts_with?(&1, ~s(SELECT d0."dashboard_id"))) == 2
  end
end
