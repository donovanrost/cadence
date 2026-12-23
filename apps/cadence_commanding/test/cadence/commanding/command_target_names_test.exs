defmodule Cadence.Commanding.CommandTargetNamesTest do
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.Commands
  alias Cadence.Commanding.Queue
  alias Cadence.CommandReviewFixtures, as: Fixtures
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint

  test "the command summary resolves scoped display names while retaining the exact target identity" do
    c = Fixtures.scope!()
    request = Fixtures.request!(c)
    id = request.source_endpoint_ref
    endpoint!(c, id, "Aurora")

    assert [%{target: ^id, target_name: "Aurora"}] = whole_history(c.org, c.mission).rows
  end

  test "an unavailable endpoint keeps its target without borrowing another mission's label" do
    c = Fixtures.scope!()
    request = Fixtures.request!(c)
    endpoint!(Fixtures.scope!(), request.source_endpoint_ref, "Foreign spacecraft")

    assert [%{target: target, target_name: nil}] = whole_history(c.org, c.mission).rows
    assert target == request.source_endpoint_ref
    assert SourceEndpoints.display_names(c.org, c.mission, [request.source_endpoint_ref]) == %{}
  end

  # The projection of every request the mission has (the reference the open set is held to).
  defp whole_history(org, mission) do
    ids = org |> Queue.list_command_requests(mission) |> Enum.map(& &1.command_request_id)
    Commands.snapshot_of(org, mission, ids)
  end

  defp endpoint!(c, id, name) do
    assert {:ok, _} =
             Cadence.SourceEndpointFixtures.persist(
               c.org,
               SourceEndpoint.new(%{
                 source_endpoint_id: id,
                 organization_id: c.org,
                 mission_id: c.mission,
                 display_name: name
               })
             )
  end
end
