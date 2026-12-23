defmodule CadenceWeb.Scaling.AttentionScalingTest do
  @moduledoc """
  `GET /counts` and `GET /action-queue` run every registered attention source, so what they read
  must not grow with the fleet (spacecraft, each with its endpoint and the mission's read models)
  or with the mission's age (command history). Replaces the query-ceiling test (P1 section 7):
  the fixed cost (QA-1) is the time target's business.

  Sync: the worlds are built once in a shared sandbox (`CadenceWeb.ScalingCase`).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Attention.Issues
  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Workspace.Readiness.QueueCache
  alias CadenceWeb.ScalingWorlds

  setup_all do
    %{
      # N1 is above `Issue.member_page_size/0` (10): a grouped issue names a page of craft, so a
      # fleet smaller than the page would still grow into it (QA-4901).
      fleet:
        Scaling.worlds(&ScalingWorlds.mission(spacecraft: &1, read_models: true), sizes: {12, 40}),
      history:
        Scaling.worlds(&ScalingWorlds.mission(spacecraft: 4, history: &1, read_models: true))
    }
  end

  for {quantity, key} <- [spacecraft: :fleet, history: :history],
      {endpoint, path} <- [{"GET /counts", "/counts"}, {"GET /action-queue", "/action-queue"}] do
    test "#{endpoint} scales with #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(key)],
        [endpoint: unquote(endpoint), quantity: unquote(quantity)],
        fn world -> get(world.conn, world.base <> unquote(path)) end
      )
    end
  end

  # The setup source asks readiness through `Readiness.QueueCache` (QA-2315): the first load of a
  # mission evaluates, the next loads read none of what the evaluation read.
  test "the queue evaluates readiness once; later loads read none of it", ctx do
    world = ctx.fleet.large
    org = world.org.organization_id
    mission = world.mission.mission_id
    scope = get(world.conn, world.base <> "/counts").assigns.current_scope

    # An event drops the findings of the mission, so the next load is a cold one.
    :ok = ScopedReadUpdates.publish(:configuration_changed, org, mission)
    :sys.get_state(QueueCache)

    cold = Scaling.block(fn -> Issues.load(scope, mission) end)
    warm = Scaling.block(fn -> Issues.load(scope, mission) end)

    assert reads_readiness?(cold)
    refute reads_readiness?(warm)
    assert warm.queries < cold.queries
  end

  # `Readiness.evaluate/2`'s own read of the installed applications: nothing else on the queue reads it.
  defp reads_readiness?(cost),
    do: Enum.any?(Map.keys(cost.statements), &(&1 =~ "application_installations"))

  defmodule Down do
    @moduledoc false
    @behaviour Cadence.Attention.Issues.Contracts.Source

    @impl true
    def source, do: "down"
    @impl true
    def actions, do: []
    @impl true
    def issues(_query), do: raise("this source is down")
    @impl true
    def counts(_org, _mission), do: raise("this source is down")
  end

  # A source that raises is a partial answer that names it, not a 500 and not a clean queue.
  test "a source that raises gives 200 with the source named in meta.unavailable_sources", ctx do
    world = ctx.fleet.small
    sources = Application.get_env(:cadence_attention, :attention_sources)
    Application.put_env(:cadence_attention, :attention_sources, [Down | sources])
    on_exit(fn -> Application.put_env(:cadence_attention, :attention_sources, sources) end)

    ExUnit.CaptureLog.capture_log(fn ->
      queue = world.conn |> get(world.base <> "/action-queue") |> json_response(200)

      assert queue["data"]["meta"] == %{
               "unavailable_sources" => [%{"source" => "down", "reason" => "failed"}]
             }

      # What the other sources said is still there.
      assert is_list(queue["data"]["items"])

      counts = world.conn |> get(world.base <> "/counts") |> json_response(200)

      assert counts["data"]["attention"]["degraded"] == [
               %{"source" => "down", "reason" => "failed"}
             ]
    end)
  end
end
