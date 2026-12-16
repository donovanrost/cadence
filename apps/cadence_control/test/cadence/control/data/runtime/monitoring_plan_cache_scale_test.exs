# planes:home control
# Compiles monitoring plans through Fleet's activation generations, which Data cannot see.
defmodule Cadence.MissionRuntime.Engine.MonitoringPlanCacheScaleTest do
  @moduledoc """
  What the plan cache saves a partition per batch (#451 T1), on a 5,000-parameter plan (0.5 to 1 MB
  of plans): the old path decoded the whole plan for every batch and scanned every monitoring plan
  and algorithm for every update; the cached path is one index lookup per update. Excluded by
  default; `mix test --include scale`.
  """
  use Cadence.DataCase, async: false

  @moduletag :scale

  alias Cadence.Catalog.MissionModel.{Expression, RuntimePlan}
  alias Cadence.MissionRuntime.Engine.MonitoringPlanCache
  alias Cadence.MonitoringPlanFixtures
  alias Cadence.Platform.ExtensionPorts
  alias Cadence.Semantics
  alias Cadence.Semantics.{PlanDecoder, State, Update}

  @parameters 5_000
  @batch 20
  @batches 50

  defp runtime_plan(target, plan_id, content) do
    %RuntimePlan{
      plan_id: plan_id,
      target: target,
      target_contract_version: "2",
      mission_model_revision_id: "rev",
      mission_model_content_sha256: "sha",
      layer_ids: [],
      compiler_version: "test",
      status: :ready,
      content_sha256: "content-#{plan_id}",
      plan: content
    }
  end

  defp plans do
    %{
      monitoring:
        runtime_plan(:monitoring, "mon-scale", %{
          policies:
            for i <- 0..(@parameters - 1) do
              %{
                policy_id: "policy:p#{i}",
                parameter_id: "p#{i}",
                minimum_violations: 2,
                default_rules: [
                  %{kind: :comparison, operator: :>, value: 10, severity: :critical},
                  %{kind: :comparison, operator: :>, value: 5, severity: :warning}
                ]
              }
            end
        }),
      algorithm:
        runtime_plan(:algorithm, "alg-scale", %{
          algorithms:
            for i <- 0..(div(@parameters, 10) - 1) do
              %{
                algorithm_id: "algorithm:#{i}",
                input_parameter_ids: ["p#{i * 10}", "p#{i * 10 + 1}"],
                outputs: [
                  %{
                    parameter_id: "d#{i}",
                    qualified_name: "/d#{i}",
                    expression:
                      Expression.new(%{
                        node: {:+, {:parameter, "p#{i * 10}"}, {:parameter, "p#{i * 10 + 1}"}},
                        result_type: :number
                      })
                  }
                ]
              }
            end
        })
    }
  end

  defp update(id, parameter, value, at) do
    Update.new(%{
      update_id: id,
      parameter_id: parameter,
      qualified_name: "/" <> parameter,
      value: value,
      raw_value: value,
      quality: :good,
      receipt_time: at,
      generation_time: at,
      producer_kind: :container,
      producer_id: "container:hk"
    })
  end

  defp batch(n) do
    at = DateTime.add(~U[2026-11-28 12:00:00.000000Z], n, :second)

    for k <- 0..(@batch - 1) do
      # A spread of parameters, some with algorithms, some past a limit.
      parameter = "p#{rem(n * 397 + k * 211, @parameters)}"
      update("u-#{n}-#{k}", parameter, rem(n + k, 20), at)
    end
  end

  test "per-batch cost of the semantic runtime on a 5,000-parameter plan, decode and scan vs the cache" do
    plans = plans()
    {:ok, cache} = MonitoringPlanCache.start_link()
    {:ok, index} = MonitoringPlanCache.acquire(cache, plans)

    old = fn n ->
      decoded = PlanDecoder.decode(plans, ExtensionPorts.registered_algorithms())
      Semantics.process(%State{}, batch(n), decoded)
    end

    new = fn n -> Semantics.process(%State{}, batch(n), index) end

    # The same results either way, on every batch measured.
    for n <- 0..(@batches - 1), do: assert(old.(n) == new.(n))

    time = fn fun ->
      times = for n <- 0..(@batches - 1), do: elem(:timer.tc(fn -> fun.(n) end), 0) / 1_000
      sorted = Enum.sort(times)
      {Enum.at(sorted, div(@batches, 2)), Enum.at(sorted, @batches - 2)}
    end

    {old_p50, old_p99} = time.(old)
    {new_p50, new_p99} = time.(new)

    IO.puts(
      "SEMANTIC BATCH of #{@batch} updates, #{@parameters}-parameter plan: " <>
        "decode and scan p50 #{Float.round(old_p50, 2)} ms / p99 #{Float.round(old_p99, 2)} ms; " <>
        "cached index p50 #{Float.round(new_p50, 2)} ms / p99 #{Float.round(new_p99, 2)} ms"
    )

    {load_us, _} = :timer.tc(fn -> MonitoringPlanCache.acquire(self_cache(), plans) end)
    IO.puts("SEMANTIC PLAN LOAD (once per plan per node): #{Float.round(load_us / 1_000, 1)} ms")

    assert new_p99 < old_p50
  end

  # A fresh cache, so the load is a miss.
  defp self_cache do
    {:ok, cache} = MonitoringPlanCache.start_link()
    cache
  end

  # Policy entries with a per-craft override, through the real compiler (#451 T2b, the 12-01
  # shape): every parameter has a mission entry and an override for sc-1, so each update resolves its
  # craft's effective policy (read the mission key and the craft's key, pick by rule_id) before it
  # evaluates. Compared with the plain plan's per-batch cost above. The compile takes a few seconds
  # and is not part of the measurement.
  defp entry_plans do
    mission = "mission-scale-#{System.unique_integer([:positive])}"
    persist_mission_scope("org-scale", mission)

    catalog = for i <- 0..(@parameters - 1), do: {"limit-#{i}", "/parameters/p#{i}", above: 10}

    authored =
      for i <- 0..(@parameters - 1),
          do: {:override, "limit-#{i}", "limit-#{i}-sc-1", ["sc-1"], above: 15}

    MonitoringPlanFixtures.compile!("org-scale", mission, catalog, authored)
  end

  # The batch's updates on the compiled parameter ids (a hash per qualified name), as sc-1's.
  defp craft_batch(n, parameter_ids) do
    for update <- batch(n) do
      index = update.parameter_id |> String.trim_leading("p") |> String.to_integer()
      parameter = elem(parameter_ids, rem(index, tuple_size(parameter_ids)))
      %{update | parameter_id: parameter, metadata: %{mission_id: "m", spacecraft_id: "sc-1"}}
    end
  end

  test "per-batch cost with policy entries and a per-craft override: each update resolves its spacecraft's policy" do
    plans = entry_plans()

    parameter_ids =
      plans
      |> PlanDecoder.decode(ExtensionPorts.registered_algorithms())
      |> Map.fetch!(:monitoring)
      |> Enum.map(& &1.parameter_id)
      |> Enum.uniq()
      |> List.to_tuple()

    {:ok, cache} = MonitoringPlanCache.start_link()
    {:ok, index} = MonitoringPlanCache.acquire(cache, plans)
    listed = plans |> PlanDecoder.decode(ExtensionPorts.registered_algorithms())

    # The batches are built outside the timing.
    batches = for n <- 0..(@batches - 1), do: craft_batch(n, parameter_ids)
    run = fn plan, updates -> Semantics.process(%State{}, updates, plan) end

    for updates <- batches, do: assert(run.(index, updates) == run.(listed, updates))

    times =
      for updates <- batches, do: elem(:timer.tc(fn -> run.(index, updates) end), 0) / 1_000

    sorted = Enum.sort(times)

    IO.puts(
      "SEMANTIC BATCH WITH ENTRIES of #{@batch} updates, #{@parameters} parameters x " <>
        "(1 mission entry + 1 craft override): cached index p50 " <>
        "#{Float.round(Enum.at(sorted, div(@batches, 2)), 3)} ms / p99 " <>
        "#{Float.round(Enum.at(sorted, @batches - 2), 3)} ms"
    )
  end
end
