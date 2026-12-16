defmodule Cadence.Contribution.Dashboards.FrameTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Contribution.Dashboards.{Frame, PlannedSourceRequest}

  @sources [:telemetry, :events]

  test "a frame turns the logical sources it is given into atoms and leaves the rest as text" do
    assert %Frame{source: :events, shape: :events} =
             Frame.normalize(%{"source" => "events", "shape" => "events"}, @sources)

    assert %Frame{source: "elsewhere"} = Frame.new(%{"source" => "elsewhere"}, @sources)
    assert %Frame{source: "events"} = Frame.normalize(%{"source" => "events"}, [])
  end

  test "a planned request resolves logical sources, dependencies included, against the list it is given" do
    request =
      PlannedSourceRequest.new(
        %{
          logical_source: "telemetry",
          source_dependencies: [%{"logical_source" => "events"}, %{"logical_source" => "nope"}]
        },
        @sources
      )

    assert request.logical_source == :telemetry
    assert [%{logical_source: :events}, %{logical_source: "nope"}] = request.source_dependencies
    assert PlannedSourceRequest.new(%{logical_source: "events"}, []).logical_source == "events"
  end
end
