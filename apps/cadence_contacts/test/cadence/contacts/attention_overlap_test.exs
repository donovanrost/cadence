defmodule Cadence.Contacts.AttentionOverlapTest do
  @moduledoc "One row for one cause: an open activation_apply issue hides the not-applied runtime."
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Attention.Issues.Merge
  alias Cadence.Contacts.{AttentionIssue, MissionRuntimeAttention}
  alias Cadence.Contacts.PassReleaseAttention
  alias Cadence.Fleet.ActivationApplyAttention

  @now ~U[2026-11-09 18:00:00Z]
  defp names, do: %{spacecraft: %{}, station: &%{ref: &1}, providers: %{}}

  defp issue(ActivationApplyAttention = module, item) do
    base = %{state: "open", raised_at: @now}
    query = %Query{scope: nil, organization_id: "org", mission_id: "mission", now: @now}
    hd(Issues.build(module, [Map.merge(base, item)], query))
  end

  defp issue(module, item) do
    base = %{state: "open", raised_at: @now}
    AttentionIssue.issue(module, Map.merge(base, item), names(), @now)
  end

  defp runtime, do: issue(MissionRuntimeAttention, %{id: "mission-1", source: "mission_runtime"})

  defp apply_issue(runtime_not_applied) do
    issue(ActivationApplyAttention, %{
      id: "activation_request_1",
      source: "activation_apply",
      runtime_not_applied: runtime_not_applied
    })
  end

  defp other, do: issue(PassReleaseAttention, %{id: "res-1", source: "pass_release"})

  test "an open activation_apply issue replaces mission_runtime" do
    assert ["activation_apply", "pass_release"] =
             [runtime(), apply_issue(true), other()] |> Merge.merge() |> Enum.map(& &1.source)
  end

  test "the activation issue is P1 only while the runtime isn't applied" do
    assert apply_issue(true).priority == 1
    assert apply_issue(false).priority == 2
  end

  test "without an activation_apply issue mission_runtime stays, P1" do
    assert [%{source: "mission_runtime", priority: 1}, %{source: "pass_release"}] =
             Merge.merge([runtime(), other()])
  end
end
