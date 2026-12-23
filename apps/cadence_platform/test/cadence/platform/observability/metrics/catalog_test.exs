defmodule Cadence.Platform.Observability.Metrics.CatalogTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.Observability.Metrics.Catalog

  # QA-601: Ecto's repo query event measures `total_time` (native units), not `duration`.
  test "the database latency histogram measures the repo event's total_time in seconds" do
    definition = Enum.find(Catalog.definitions(), &(&1.name == "db.client.operation.duration"))

    assert definition.event_name == [:cadence, :repo, :query]

    native = System.convert_time_unit(250, :millisecond, :native)

    assert_in_delta definition.measurement.(%{total_time: native}, %{}), 0.25, 1.0e-6
    assert definition.measurement.(%{duration: native}, %{}) == nil
  end
end
