defmodule Cadence.Commanding.Queue.RequestBasisKeyedTest do
  @moduledoc """
  `RequestBasis.resolve_keyed/3` (R38, QA-1906): the basis of many requests on different endpoints
  is read once for all of them (the active generation, the fleet entries and each model), and each
  answer is the one `resolve_basis_of/3` gives the request alone.
  """
  use Cadence.DataCase, async: false

  import Cadence.CommandGroupFixtures

  alias Cadence.Commanding.CommandGroups.GroupSubmission
  alias Cadence.Commanding.Queue
  alias Cadence.Commanding.Queue.Groups.GroupStore

  defp members(c, count) do
    craft = Enum.take(c.spacecraft, count)
    draft = draft(craft, [command(c, "SET_SIGNED", %{"counter" => 1})])

    {:ok, group} =
      GroupSubmission.submit(c.scope, c.mission, draft, preflight_digest: digest(c, draft))

    GroupStore.members(c.org, c.mission, group.command_group_id)
  end

  defp count_queries(fun) do
    ref = make_ref()
    me = self()
    handler = "request-basis-#{inspect(ref)}"

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measure, _meta, _cfg -> if self() == me, do: send(me, {:query, ref}) end,
      nil
    )

    try do
      result = fun.()
      {drain(ref, 0), result}
    after
      :telemetry.detach(handler)
    end
  end

  defp drain(ref, n) do
    receive do
      {:query, ^ref} -> drain(ref, n + 1)
    after
      0 -> n
    end
  end

  test "every request gets the basis it gets alone, on a fleet" do
    c = setup!(6)
    pin_fleet!(c)
    members = members(c, 6)

    keyed = Queue.resolve_request_bases(c.org, c.mission, members)
    assert map_size(keyed) == 1

    for member <- members do
      assert {:ok, alone} = Queue.resolve_request_basis(c.org, c.mission, member)
      assert {:ok, together} = keyed[{member.mission_model_revision_id, member.command_id}]
      assert together.runtime_plan_id == alone.runtime_plan_id
      assert together.mission_model_revision_id == alone.mission_model_revision_id
    end
  end

  test "an endpoint that is not commanding gets the error it gets alone" do
    c = setup!(2)
    pin_fleet!(c)
    [member | _] = members(c, 2)
    stranger = %{member | source_endpoint_ref: "spacecraft_runtime:nobody", command_id: "other"}

    assert {:error, alone} = Queue.resolve_request_basis(c.org, c.mission, stranger)

    assert [{:error, ^alone}] =
             c.org |> Queue.resolve_request_bases(c.mission, [stranger]) |> Map.values()
  end

  test "the same number of statements for 2 endpoints as for 8" do
    c = setup!(8)
    pin_fleet!(c)
    all = members(c, 8)
    few = Enum.take(all, 2)

    {few_queries, _} = count_queries(fn -> Queue.resolve_request_bases(c.org, c.mission, few) end)

    {many_queries, _} =
      count_queries(fn -> Queue.resolve_request_bases(c.org, c.mission, all) end)

    assert few_queries == many_queries, "#{few_queries} for 2 endpoints, #{many_queries} for 8"
  end
end
