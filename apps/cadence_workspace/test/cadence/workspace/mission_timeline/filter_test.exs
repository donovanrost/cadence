defmodule Cadence.Workspace.MissionTimeline.FilterTest do
  @moduledoc """
  R87 (QA-4503): the severity floor and the raw-kind prefixes are predicates of the operational
  store's read. They are supersets of the exact per-entry rules, never narrower, and a prefix is
  matched literally.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Workspace.EventSentences
  alias Cadence.Workspace.MissionTimeline.Filter

  @org "org-filter-r87"
  @mission "mission-filter-r87"
  @at ~U[2026-09-01 00:00:00.000000Z]

  setup do
    persist_mission_scope(@org, @mission)

    for {{kind, category, severity}, i} <-
          Enum.with_index([
            {:source_health_degraded, :data_source, :info},
            {:source_watermark_retreated, :data_source, :info},
            {:scheduled_contact_canceled, :contact, :warning},
            {:provider_audit_recorded, :security, :error},
            {:transport_event_handled, :comms, :critical},
            {:source_watermark_settled, :data_source, :info}
          ]) do
      assert {:ok, _} =
               OperationalEvents.persist_event(
                 Event.new(%{
                   event_id: "r87-filter-#{i}",
                   organization_id: @org,
                   mission_id: @mission,
                   occurred_at: DateTime.add(@at, i),
                   recorded_at: DateTime.add(@at, i),
                   category: category,
                   kind: kind,
                   severity: severity
                 })
               )
    end

    :ok
  end

  defp kinds(where) do
    @org
    |> OperationalEvents.list_events(@mission, where: where)
    |> Enum.map(&to_string(&1.kind))
    |> Enum.sort()
  end

  test "the caution floor lets through the stored warnings, errors, criticals and the caution kinds" do
    assert kinds(Filter.severity_at_least(:caution, :operational)) ==
             Enum.sort(~w(scheduled_contact_canceled provider_audit_recorded
                          transport_event_handled source_watermark_retreated))
  end

  test "the critical floor lets through errors and criticals" do
    assert kinds(Filter.severity_at_least(:critical, :operational)) ==
             ~w(provider_audit_recorded transport_event_handled)
  end

  test "every kind whose sentence can raise to caution is in the caution floor" do
    # The `:caution` sentences (`source_watermark_retreated` twice, `contact_scid_mismatch` once)
    # are what `caution_kinds/0` names. A fourth means the list, and so the SQL, is stale.
    code =
      "../../../../lib/cadence/workspace/event_sentences.ex"
      |> Path.expand(__DIR__)
      |> File.read!()
      |> String.split("\n")
      |> Enum.reject(&(&1 |> String.trim_leading() |> String.starts_with?("#")))

    assert Enum.count(code, &String.contains?(&1, ":caution")) == 3

    assert EventSentences.caution_kinds() == [
             "source_watermark_retreated",
             "contact_scid_mismatch"
           ]
  end

  test "a prefix is matched literally and a list may mix exact kinds and prefixes" do
    assert kinds(Filter.raw_kinds([], ["source_health_"], :operational)) == [
             "source_health_degraded"
           ]

    assert kinds(Filter.raw_kinds([], ["source_h_alth_"], :operational)) == []
    assert kinds(Filter.raw_kinds([], ["source%"], :operational)) == []

    assert kinds(
             Filter.raw_kinds(["transport_event_handled"], ["source_watermark_"], :operational)
           ) ==
             ~w(source_watermark_retreated source_watermark_settled transport_event_handled)

    assert Filter.raw_kinds([], [], :operational) == nil
  end
end
