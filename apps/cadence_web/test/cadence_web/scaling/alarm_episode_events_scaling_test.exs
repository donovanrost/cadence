defmodule CadenceWeb.Scaling.AlarmEpisodeEventsScalingTest do
  @moduledoc """
  QA-13201: `GET /alarm-episodes/:id` carries the newest K events (K = 100), the episode's total,
  and the last escalation, so the detail does not grow with the episode's history. A flapping point
  that stays open for days has thousands of events.

    * 4 vs 40 events per episode: the same statements; rows grow with the events held (all of them
      at this size), never beyond them.
    * K vs 10 x K events: the same statements and the same rows; the episode's total and its last
      escalation (the oldest event) are still right.
  """
  use CadenceWeb.ScalingCase, async: false

  import Ecto.Query

  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Alarms.{EpisodeEventRow, EpisodeRow, Episodes}
  alias CadenceWeb.ScalingWorlds

  @k 100

  setup_all do
    %{
      small_history: Scaling.worlds(&world/1, sizes: {4, 40}),
      long_history: Scaling.worlds(&world/1, sizes: {@k, 10 * @k})
    }
  end

  # One open episode whose history is `events` events long: the oldest is an escalation (it
  # dropped the acknowledgement); the rest are people's notes, newer than it.
  defp world(events) do
    world = ScalingWorlds.mission(spacecraft: 4)
    [craft | _others] = world.spacecraft
    at = DateTime.add(DateTime.utc_now(), -86_400)

    {:ok, _changed} =
      Episodes.observe(Repo, %{
        source: "catalog_monitoring",
        organization_id: world.org.organization_id,
        mission_id: world.mission.mission_id,
        spacecraft_id: craft.spacecraft_id,
        subject_key: "VBAT/#{craft.spacecraft_id}",
        parameter_ref: "VBAT",
        point_name: "VBAT",
        level: :caution,
        source_state: "caution",
        value: 23.1,
        observed_at: at,
        evaluated_at: at,
        ref: "ref-#{craft.spacecraft_id}"
      })

    episode_id =
      Repo.one!(
        from(e in EpisodeRow,
          where: e.mission_id == ^world.mission.mission_id,
          select: e.episode_id
        )
      )

    rows =
      for i <- 1..(events - 1) do
        %{
          event_id: "#{episode_id}-e#{String.pad_leading("#{i}", 6, "0")}",
          episode_id: episode_id,
          organization_id: world.org.organization_id,
          mission_id: world.mission.mission_id,
          kind: if(i == 1, do: "escalated", else: "note"),
          actor: nil,
          at: DateTime.add(at, i),
          source_ref: nil,
          payload:
            if(i == 1,
              do: %{"to" => "critical", "acknowledgement_cleared" => true},
              else: %{"note" => "n#{i}"}
            )
        }
      end

    {_n, _} = Repo.insert_all(EpisodeEventRow, rows)
    Map.put(world, :episode_id, episode_id)
  end

  test "4 vs 40 events per episode: the same statements, rows only for the events held", ctx do
    Scaling.assert_scales(
      ctx.small_history,
      [endpoint: "GET /alarm-episodes/:id [events 4 vs 40]", class: :output],
      fn world ->
        conn = get(world.conn, world.base <> "/alarm-episodes/#{world.episode_id}")
        data = json_response(conn, 200)["data"]
        assert length(data["events"]) <= @k
        assert is_integer(data["events_total"])
        conn
      end
    )
  end

  test "K vs 10 x K events: the same statements and rows, the total and the escalation kept",
       ctx do
    large = ctx.long_history.large

    Scaling.assert_scales(
      ctx.long_history,
      [endpoint: "GET /alarm-episodes/:id [events K vs 10K]", class: :constant],
      fn world ->
        conn = get(world.conn, world.base <> "/alarm-episodes/#{world.episode_id}")
        data = json_response(conn, 200)["data"]
        assert length(data["events"]) <= @k
        conn
      end
    )

    conn = get(large.conn, large.base <> "/alarm-episodes/#{large.episode_id}")
    data = json_response(conn, 200)["data"]
    assert length(data["events"]) == @k
    assert data["events_total"] == 10 * @k
    assert is_binary(data["events_older_cursor"])

    assert %{
             "to" => "critical",
             "acknowledgement_cleared" => true,
             "acknowledged_before" => false,
             "acknowledged_after" => false
           } = data["last_escalation"]

    # The escalation is the second-oldest event: not among the newest K.
    refute Enum.any?(data["events"], &(&1["kind"] == "escalated"))
  end
end
