defmodule Cadence.DataConnections.DataSourceDirectoryReadTest do
  @moduledoc """
  QA-2114 (R89): listing the data sources is a read. With a watermark window pending in the
  coalescer, the read opens no transaction and writes nothing, yet the freshness it reports
  still includes the pending observation (the window is overlaid in memory, never flushed).
  """
  use Cadence.DataCase, async: false

  alias Cadence.DataConnections.DataSourceDirectory
  alias Cadence.DataConnections.DataSourceViews
  alias Cadence.DataConnections.SourceWatermarks

  @write ~r/\b(insert|update|delete|savepoint|begin|commit)\b|advisory/i

  setup do
    suffix = System.unique_integer([:positive])
    %{org: "org-r89-#{suffix}", mission: "mission-r89-#{suffix}"}
  end

  defp observe(c, data_source_id, at) do
    SourceWatermarks.observe_many(
      [
        %{
          organization_id: c.org,
          mission_id: c.mission,
          logical_source: :telemetry,
          data_source_id: data_source_id,
          source_binding_id: "binding",
          realm: :flight,
          replay_run_id: nil,
          dataset: nil,
          complete_through: at,
          latest_receipt_time: at,
          retention_starts_at: at,
          sample_count: 1,
          confidence: :best_effort,
          reason: :telemetry_storage_write,
          observed_at: at,
          payload: %{
            kind: "telemetry_storage_write",
            observation_count: 1,
            first_sample_id: "a",
            last_sample_id: "a",
            replay_run_id: nil
          }
        }
      ],
      publish_facts?: false
    )
  end

  defp statements(fun) do
    parent = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:cadence, :repo, :query],
      fn _event, _measurements, %{query: query}, _config ->
        if self() == parent, do: send(parent, {:statement, query})
      end,
      nil
    )

    try do
      fun.()
      drain([])
    after
      :telemetry.detach(id)
    end
  end

  defp drain(acc) do
    receive do
      {:statement, query} -> drain([query | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "listing the sources with a pending window issues no write statement", c do
    :ok = observe(c, "ds-r89", ~U[2026-12-19 10:00:00.000000Z])

    queries = statements(fn -> DataSourceDirectory.list(c.org, c.mission) end)

    assert queries != []
    assert [] == Enum.filter(queries, &(&1 =~ @write))

    # The window is still pending: nothing was written, so a flush has work to do.
    assert [] == SourceWatermarks.list_source_watermark_statuses(c.org, c.mission)
  end

  test "the freshness includes the pending window and the stored row, newest first", c do
    stored = ~U[2026-12-19 09:00:00.000000Z]
    pending = ~U[2026-12-19 10:00:00.000000Z]

    :ok = observe(c, "ds-r89", stored)
    :ok = SourceWatermarks.flush_mission(c.mission)
    :ok = observe(c, "ds-r89", pending)
    :ok = observe(c, "ds-r89-other", stored)

    queries =
      statements(fn ->
        assert %{"ds-r89" => ^pending, "ds-r89-other" => ^stored} =
                 DataSourceViews.latest_receipts_by_source(c.org, c.mission)
      end)

    assert [] == Enum.filter(queries, &(&1 =~ @write))
  end
end
