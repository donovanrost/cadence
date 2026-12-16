defmodule Cadence.Telemetry.AlarmEpisodes.QueueSourceTest do
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues.Merge
  alias Cadence.Telemetry.AlarmEpisodes.QueueSource

  @now ~U[2026-11-08 02:41:17Z]

  defp episode(spacecraft_id, severity, opts) do
    %{
      id: "ep-#{spacecraft_id}-#{Keyword.get(opts, :point_id, "EPS.VBAT")}",
      source: Keyword.get(opts, :source, :ground_limit),
      status: Keyword.get(opts, :status, :new),
      severity: severity,
      source_state: Keyword.get(opts, :condition, "red_low"),
      spacecraft_id: spacecraft_id,
      point: %{
        id: Keyword.get(opts, :point_id, "EPS.VBAT"),
        name: Keyword.get(opts, :point_name, "VBAT"),
        unit: "V"
      },
      opened_at: Keyword.get(opts, :opened_at, ago(5)),
      last_value: Keyword.get(opts, :value, 23.1),
      assignee: Keyword.get(opts, :assignee),
      acknowledged_by:
        if(Keyword.get(opts, :status) == :acknowledged,
          do: %{kind: "user", id: "u1", name: "Mira K."}
        )
    }
  end

  defp ago(seconds), do: DateTime.add(@now, -seconds)

  # The queue: the issues in the merge's order.
  defp queue(episodes, craft) do
    episodes |> QueueSource.build(MapSet.new(craft)) |> Merge.merge()
  end

  defp ids(issues), do: Enum.map(issues, & &1.id)

  describe "alarms" do
    test "groups each spacecraft's worst episode by source, point and condition, critical first" do
      issues =
        queue(
          [
            episode("a", :critical, opened_at: ago(100)),
            episode("a", :caution, point_id: "THM.T1", condition: "yellow_high"),
            episode("b", :critical, opened_at: ago(400), value: 22.8),
            episode("c", :caution, point_id: "THM.T1", condition: "yellow_high")
          ],
          ~w(a b c)
        )

      assert ids(issues) == [
               "alarm:ground_limit:critical:EPS.VBAT:red_low",
               "alarm:ground_limit:caution:THM.T1:yellow_high"
             ]

      [critical, caution] = issues
      assert critical.priority == 1
      assert critical.fields.source == :ground_limit
      assert critical.count == 2
      assert critical.fields.acknowledged == 0
      assert critical.since == ago(400)
      assert critical.spacecraft_ids == ["b", "a"]

      assert %{value: 22.8, episode_id: "ep-b-EPS.VBAT", status: :new} =
               critical.fields.member_extras["b"]

      assert critical.fields.point == %{id: "EPS.VBAT", name: "VBAT", subsystem: nil, unit: "V"}
      assert critical.fields.condition == "red_low"

      assert caution.priority == 2
      assert caution.spacecraft_ids == ["c"]
      assert Merge.counts(issues) == %{p1: 1, p2: 1, p3: 0, spacecraft_p1: 2}
    end

    test "sources don't merge; fully acknowledged issues sort after the rest of their priority" do
      issues =
        queue(
          [
            episode("a", :critical, status: :acknowledged, opened_at: ago(900)),
            episode("b", :critical, source: :catalog_monitoring, opened_at: ago(10)),
            episode("c", :critical, point_id: "EPS.I", opened_at: ago(20))
          ],
          ~w(a b c)
        )

      assert ids(issues) == [
               "alarm:ground_limit:critical:EPS.I:red_low",
               "alarm:catalog_monitoring:critical:EPS.VBAT:red_low",
               "alarm:ground_limit:critical:EPS.VBAT:red_low"
             ]

      last = List.last(issues)
      assert last.fields.acknowledged == 1
      assert last.acknowledged?
      assert %{acknowledged_by: %{name: "Mira K."}} = last.fields.member_extras["a"]
    end

    test "prefers an unacknowledged episode as a spacecraft's worst; ignores cleared and unknown" do
      issues =
        queue(
          [
            episode("a", :critical, status: :acknowledged, opened_at: ago(1)),
            episode("a", :critical, point_id: "EPS.I", opened_at: ago(50)),
            %{episode("a", :critical, point_id: "X") | status: :cleared},
            episode("ghost", :critical, [])
          ],
          ["a"]
        )

      assert [%{fields: %{point: %{id: "EPS.I"}}}] = issues
    end
  end

  describe "flight events" do
    test "catalog state alarms are flight events, grouped by point name and value across revisions" do
      issues =
        queue(
          [
            mode("a", "rev1:MODE", "enumerated", ago(300)),
            mode("b", "rev2:MODE", "enumerated", ago(100)),
            # Opened before rule kinds were recorded: a state value is a flight event.
            mode("c", "rev1:MODE", nil, ago(50))
          ],
          ~w(a b c)
        )

      assert [
               %{
                 kind: :flight_event,
                 id: ~s(flight_event:critical:MODE:"SAFE"),
                 priority: 1,
                 count: 3,
                 lead?: true,
                 spacecraft_ids: ["a" | _],
                 fields: %{
                   source: :catalog_monitoring,
                   event: %{value_json: ~s("SAFE"), entered_at: entered},
                   member_extras: %{"a" => %{first_crossed_at: entered}}
                 }
               } = flight
             ] = issues

      assert entered == ago(300)
      assert Merge.counts([flight]).spacecraft_p1 == 3
    end

    test "numeric catalog alarms and ground limits stay alarms" do
      issues =
        queue(
          [
            with_rule(episode("a", :critical, source: :catalog_monitoring), "comparison"),
            episode("b", :critical, source: :catalog_monitoring),
            episode("c", :critical, value: "SAFE")
          ],
          ~w(a b c)
        )

      assert Enum.all?(issues, &(&1.kind == :alarm and not Map.has_key?(&1.fields, :event)))
    end

    test "a spacecraft gives its worst alarm and its worst flight event; ties put the event first" do
      issues =
        queue(
          [
            episode("a", :critical, source: :catalog_monitoring, opened_at: ago(60)),
            mode("a", "rev1:MODE", "enumerated", ago(60))
          ],
          ["a"]
        )

      assert [%{kind: :flight_event}, %{kind: :alarm}] = issues
    end
  end

  defp mode(spacecraft_id, point_id, rule_kind, opened_at) do
    spacecraft_id
    |> episode(:critical,
      source: :catalog_monitoring,
      point_id: point_id,
      point_name: "MODE",
      value: "SAFE",
      condition: "critical",
      opened_at: opened_at
    )
    |> with_rule(rule_kind)
  end

  defp with_rule(episode, nil), do: episode
  defp with_rule(episode, kind), do: Map.put(episode, :context, %{"rule_kind" => kind})
end
