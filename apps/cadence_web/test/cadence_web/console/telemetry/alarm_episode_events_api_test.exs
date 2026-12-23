defmodule CadenceWeb.Console.Telemetry.AlarmEpisodeEventsAPITest do
  @moduledoc """
  QA-13201: an episode detail carries its newest 100 events, the total, the cursor of the page
  before them and the last escalation; `GET /alarm-episodes/:id/events` pages the older ones.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Alarms.EpisodeEventRow
  alias CadenceWeb.MissionReadModelFixtures
  alias CadenceWeb.TestFixtures

  @k 100

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!(display_name: "Mira K.")
    TestFixtures.grant_membership!(user, org)
    mission = TestFixtures.persist_mission!(org)
    MissionReadModelFixtures.seed_mission_read_models(org.organization_id, mission.mission_id)
    c = %{user: user, org: org, mission: mission}
    Map.put(c, :episode_id, episode_id(c))
  end

  defp path(c, suffix),
    do: "/api/v1/missions/#{c.mission.mission_id}/alarm-episodes" <> suffix

  defp episode_id(c) do
    conn = TestFixtures.member_conn(c.user)

    [%{"id" => id}] =
      conn |> get(path(c, "")) |> json_response(200) |> get_in(["data", "episodes"])

    id
  end

  defp read(c, suffix, status \\ 200),
    do: c.user |> TestFixtures.member_conn() |> get(path(c, suffix)) |> json_response(status)

  # `notes` events a day from now on, in order, then the given extra events before them.
  defp add_events!(c, kinds_and_payloads) do
    base = DateTime.add(DateTime.utc_now(), 3_600)

    rows =
      kinds_and_payloads
      |> Enum.with_index(1)
      |> Enum.map(fn {{kind, payload}, i} ->
        %{
          event_id: "#{c.episode_id}-t#{String.pad_leading("#{i}", 6, "0")}",
          episode_id: c.episode_id,
          organization_id: c.org.organization_id,
          mission_id: c.mission.mission_id,
          kind: kind,
          actor: nil,
          at: DateTime.add(base, i),
          source_ref: nil,
          payload: payload
        }
      end)

    {_n, _} = Repo.insert_all(EpisodeEventRow, rows)
  end

  defp notes(n), do: for(i <- 1..n, do: {"note", %{"note" => "n#{i}"}})

  test "the detail carries the newest events, the total and the cursor of the older page", c do
    add_events!(c, notes(250))

    data = read(c, "/#{c.episode_id}")["data"]

    # The seeded `raised` event and 250 notes: the newest 100 are the last notes, oldest first.
    assert data["events_total"] == 251
    assert length(data["events"]) == @k
    assert List.first(data["events"])["payload"]["note"] == "n151"
    assert List.last(data["events"])["payload"]["note"] == "n250"
    assert is_binary(data["events_older_cursor"])
    assert data["last_escalation"] == nil
  end

  test "a short history has every event, no older cursor", c do
    add_events!(c, notes(3))
    data = read(c, "/#{c.episode_id}")["data"]
    assert data["events_total"] == 4
    assert length(data["events"]) == 4
    assert data["events_older_cursor"] == nil
  end

  test "the events route pages back through the history without gaps or repeats", c do
    add_events!(c, notes(250))
    detail = read(c, "/#{c.episode_id}")["data"]

    first = read(c, "/#{c.episode_id}/events?limit=120&cursor=#{detail["events_older_cursor"]}")
    assert length(first["data"]["events"]) == 120
    assert is_binary(first["meta"]["next_cursor"])

    second = read(c, "/#{c.episode_id}/events?limit=120&cursor=#{first["meta"]["next_cursor"]}")
    assert length(second["data"]["events"]) == 31
    assert second["meta"]["next_cursor"] == nil

    ids =
      Enum.map(
        second["data"]["events"] ++ first["data"]["events"] ++ detail["events"],
        & &1["id"]
      )

    assert length(ids) == 251
    assert ids == Enum.uniq(ids)
    assert hd(second["data"]["events"])["kind"] == "raised"
  end

  test "the first page without a cursor is the newest, the limit is 1 to 200", c do
    add_events!(c, notes(5))
    page = read(c, "/#{c.episode_id}/events?limit=2")

    assert [%{"payload" => %{"note" => "n4"}}, %{"payload" => %{"note" => "n5"}}] =
             page["data"]["events"]

    assert is_binary(page["meta"]["next_cursor"])

    for bad <- ["0", "201", "x"] do
      assert %{"error" => _} = read(c, "/#{c.episode_id}/events?limit=#{bad}", 422)
    end

    assert read(c, "/#{c.episode_id}/events?limit=200")
  end

  test "a bad cursor and an unknown episode are refused", c do
    read(c, "/#{c.episode_id}/events?cursor=nonsense", 422)
    read(c, "/no-such-episode/events", 404)
  end

  test "another organization's mission is not found", c do
    other = TestFixtures.persist_user!(display_name: "Other")
    TestFixtures.grant_membership!(other, TestFixtures.persist_org!())

    assert %{"error" => %{"code" => "mission_not_found"}} =
             other
             |> TestFixtures.member_conn()
             |> get(path(c, "/#{c.episode_id}/events"))
             |> json_response(404)
  end

  test "the last escalation is on the detail whatever the history after it", c do
    add_events!(
      c,
      [
        {"acknowledged", %{}},
        {"escalated", %{"to" => "critical", "acknowledgement_cleared" => true}}
      ] ++
        notes(@k + 20)
    )

    data = read(c, "/#{c.episode_id}")["data"]
    refute Enum.any?(data["events"], &(&1["kind"] == "escalated"))

    assert %{
             "to" => "critical",
             "acknowledgement_cleared" => true,
             "acknowledged_before" => true,
             "acknowledged_after" => false
           } = data["last_escalation"]
  end

  test "an escalation with no flag in its payload reports none", c do
    add_events!(c, [{"escalated", %{"to" => "critical"}}, {"acknowledged", %{}}])
    data = read(c, "/#{c.episode_id}")["data"]

    assert %{
             "acknowledgement_cleared" => nil,
             "acknowledged_before" => false,
             "acknowledged_after" => true
           } =
             data["last_escalation"]
  end
end
