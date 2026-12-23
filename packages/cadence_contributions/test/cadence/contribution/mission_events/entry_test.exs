defmodule Cadence.Contribution.MissionEvents.EntryTest do
  use ExUnit.Case, async: true

  alias Cadence.Contribution.MissionEvents.Entry

  defp attrs(kind) do
    %{
      mission_id: "m1",
      occurred_at: ~U[2026-12-17 00:00:00Z],
      category: :operations,
      kind: kind,
      title: "T",
      source_record_kind: :operational_event,
      source_record_id: "r1"
    }
  end

  test "a stored kind string becomes the contribution's atom when it is declared" do
    assert %Entry{kind: :dashboard_config_changed} =
             Entry.new(attrs("dashboard_config_changed"), [:dashboard_config_changed])
  end

  test "an unknown kind never raises: it stays a string (QA-3501)" do
    kind = "kind_nobody_declared_#{System.unique_integer([:positive])}"
    assert %Entry{kind: ^kind} = Entry.new(attrs(kind), [:dashboard_config_changed])
  end

  for field <- [:source_record_kind, :category, :severity, :subject_kind] do
    test "an unknown #{field} never raises: it stays a string (QA-3501)" do
      value = "#{unquote(field)}_nobody_loaded_#{System.unique_integer([:positive])}"
      entry = Entry.new(Map.put(attrs("dashboard_config_changed"), unquote(field), value))
      assert Map.fetch!(entry, unquote(field)) == value
      assert is_binary(entry.mission_event_id)
    end
  end

  test "a known source record kind string becomes its atom" do
    assert %Entry{source_record_kind: :operational_event, severity: :warning} =
             Entry.new(
               attrs("x")
               |> Map.merge(%{source_record_kind: "operational_event", severity: "warning"})
             )
  end

  test "the mission event id is built from an unknown source record kind string" do
    kind = "src_nobody_loaded_#{System.unique_integer([:positive])}"
    entry = Entry.new(Map.put(attrs("x"), :source_record_kind, kind))
    assert entry.mission_event_id == "mission_event:m1:#{kind}:r1"
  end
end
