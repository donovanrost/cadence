defmodule CadenceWeb.Console.Attention.ActionQueueCharacterizationTest do
  @moduledoc """
  Pins the whole action-queue response (items, order, grouping, metadata) for one seeded mission
  that holds every queue kind (S4b). Recorded from the code before the queue kinds became attention
  sources, so the move can't change the wire shape: only the added per-item `actions` key is
  dropped before comparing. Times are shown as seconds from the test's base instant, generated ids as
  placeholders.

  Regenerate the golden (only when the wire is meant to change) with `ACTION_QUEUE_GOLDEN=1`.
  """
  use CadenceWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Cadence.Attention.Issues
  alias Cadence.Attention.Issues.Contracts.{Query, Source}
  alias Cadence.Attention.Issues.Registry
  alias Cadence.Contacts.Bookings.BookingResolutions.Row, as: BookingRow
  alias Cadence.Contacts.Bookings.ProviderReservations
  alias Cadence.Contacts.Settlement.PassResults.Row, as: PassResult
  alias Cadence.Fleet.ChangeSets.{ChangeRow, ChangeSetRow}
  alias Cadence.Fleet.SourceEndpoints.Contracts.SourceEndpoint
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.AlarmActions
  alias Cadence.Telemetry.Alarms.{EpisodeRow, Episodes}
  alias CadenceWeb.MissionReadModelFixtures
  alias CadenceWeb.TestFixtures

  @golden Path.expand("../../../support/golden/action_queue.json", __DIR__)
  @craft [
    "spacecraft-002",
    "spacecraft-003",
    "spacecraft-004",
    "spacecraft-005",
    "spacecraft-006"
  ]

  setup do
    c = Cadence.ProviderChangeFixtures.setup_contact()
    user = TestFixtures.persist_user!(display_name: "Mira K.")
    TestFixtures.grant_membership!(user, c.organization)
    org = c.organization_id
    mission = c.mission_id
    MissionReadModelFixtures.seed_mission_read_models(org, mission)

    base = %{DateTime.truncate(DateTime.utc_now(), :second) | microsecond: {0, 6}}
    conn = TestFixtures.member_conn(user)
    scope = get(conn, "/api/v1/missions/#{mission}/counts").assigns.current_scope

    seed(%{org: org, mission: mission, base: base, scope: scope, reservation: c.reservation})

    %{conn: conn, org: org, mission: mission, base: base}
  end

  test "the whole queue of a mission holding every kind", c do
    data =
      c.conn
      |> get("/api/v1/missions/#{c.mission}/action-queue")
      |> json_response(200)
      |> Map.fetch!("data")

    actual =
      data
      |> Map.delete("observed_at")
      |> Map.update!("items", fn items -> Enum.map(items, &Map.delete(&1, "actions")) end)
      |> normalize(c.base)
      |> Jason.encode!(pretty: true)

    if System.get_env("ACTION_QUEUE_GOLDEN") do
      File.write!(@golden, actual <> "\n")
    end

    assert actual <> "\n" == File.read!(@golden)

    kinds = data["items"] |> Enum.map(& &1["kind"]) |> Enum.uniq() |> Enum.sort()

    assert kinds ==
             ~w(alarm approval attention change_set_stale command_failed flight_event limits_not_configured missed_pass never_heard setup stale station)
  end

  # The cheap count (`/counts`, which reads no issue) must say what the queue lists: for every
  # source that counts, in the mission that holds every kind, `counts/2` equals the open and the
  # acknowledged issues of `issues/1`. A count that drifts from its source's rule fails here, not in
  # the badge. (Per-source worlds with a non-zero count: each source's own test asserts its count.)
  test "every counting source counts what its issues list", c do
    scope = get(c.conn, "/api/v1/missions/#{c.mission}/counts").assigns.current_scope
    query = Query.new(scope, c.mission, DateTime.utc_now())

    counting =
      Enum.filter(Registry.sources(), &Source.implements?(&1, :counts, 2))

    assert length(counting) > 10

    for source <- counting do
      issues = source.issues(query)
      acknowledged = Enum.count(issues, & &1.acknowledged?)
      expected = %{open: length(issues) - acknowledged, acknowledged: acknowledged}

      assert source.counts(c.org, c.mission) == expected,
             "#{source.source()}: counts/2 differs from its issues"
    end

    # The engine's own counts sum what the sources count (less the superseded), and never read an issue.
    assert %{degraded: []} = Issues.counts(c.org, c.mission)
  end

  # -- seeds -------------------------------------------------------------------

  defp seed(c) do
    for id <- @craft, do: craft!(c, id)
    stale!(c, "spacecraft-003")
    alarms!(c)
    failed_command!(c)
    approval!(c)
    change_set!(c)
    missed_passes!(c)
    station_issue!(c)
    conflict!(c)
    :ok
  end

  defp craft!(c, id) do
    MissionReadModelFixtures.persist_api_spacecraft!(c.org, c.mission, %{
      spacecraft_id: id,
      display_name: String.upcase(id)
    })
  end

  # A craft heard long ago with no limit violation: stale. The others stay never heard.
  defp stale!(c, id) do
    ref = "sc-" <> String.slice(id, -3, 3)

    endpoint =
      SourceEndpoint.new(%{
        source_endpoint_id: "source-endpoint-#{id}",
        organization_id: c.org,
        mission_id: c.mission,
        spacecraft_id: id,
        source_ref: ref,
        display_name: String.upcase(id)
      })

    {:ok, _} = Cadence.SourceEndpointFixtures.persist(c.org, endpoint)

    {:ok, _} =
      Cadence.IngressTestSupport.process_and_persist_telemetry_ingress(
        MissionReadModelFixtures.raw_evidence_fixture(c.mission, ref, 5, 5, 1_700_000_500)
      )
  end

  defp alarms!(c) do
    observe!(c, "spacecraft-004", :critical, "VBAT", 22.1, 600)
    observe!(c, "spacecraft-005", :caution, "TEMP", 71.0, 500)
    observe!(c, "spacecraft-006", :critical, "MODE", "SAFE", 400)
    observe!(c, "spacecraft-002", :critical, "MODE", "SAFE", 300)

    id =
      Repo.one!(
        from(e in EpisodeRow, where: e.spacecraft_id == "spacecraft-005", select: e.episode_id)
      )

    {:ok, _} = AlarmActions.acknowledge(c.scope, c.mission, id)
  end

  defp observe!(c, craft, level, point, value, ago) do
    at = DateTime.add(c.base, -ago)

    {:ok, _} =
      Episodes.observe(Repo, %{
        source: "catalog_monitoring",
        organization_id: c.org,
        mission_id: c.mission,
        spacecraft_id: craft,
        subject_key: "#{point}/#{craft}",
        parameter_ref: point,
        point_name: point,
        level: level,
        source_state: "#{level}",
        value: value,
        observed_at: at,
        evaluated_at: at,
        ref: "ref-#{craft}-#{point}"
      })
  end

  defp failed_command!(c) do
    request =
      Cadence.CommandReviewFixtures.request!(%{org: c.org, mission: c.mission}, %{
        command_request_id: "request-failed-1",
        source_endpoint_ref: "source-endpoint-spacecraft-003",
        lifecycle_state: :released,
        verification_state: :failed,
        requested_at: DateTime.add(c.base, -7_200)
      })

    request
  end

  defp approval!(c) do
    Cadence.CommandMemberFixtures.group!(c.org, c.mission, :approval_pending)
  end

  defp change_set!(c) do
    old = DateTime.add(c.base, -30 * 3_600)

    Repo.insert!(%ChangeSetRow{
      change_set_id: "change_set-char",
      organization_id: c.org,
      mission_id: c.mission,
      state: "open",
      lane: "configuration",
      version: 1,
      base_revision_number: 1,
      opened_by: %{"kind" => "user", "id" => "u1", "name" => "Mira K."},
      opened_at: old
    })

    Repo.insert!(%ChangeRow{
      change_id: "change-char-1",
      change_set_id: "change_set-char",
      organization_id: c.org,
      mission_id: c.mission,
      author: %{"kind" => "user", "id" => "u1", "name" => "Mira K."},
      author_key: "user:u1",
      staged_at: old,
      summary: "Add craft",
      state: "staged",
      position: 1
    })
  end

  defp missed_passes!(c) do
    missed!(c, "res-missed-p1", "spacecraft-004", -5_400)
    missed!(c, "res-missed-p2", "spacecraft-005", -3_600)
    # spacecraft-005 has a booked contact inside the horizon: P2.
    reserve!(c, 40, "svb", "spacecraft-005", 2 * 3_600, :confirmed)
  end

  defp missed!(c, id, craft, aos_offset) do
    aos = DateTime.add(c.base, aos_offset)

    %PassResult{}
    |> PassResult.changeset(%{
      provider_reservation_id: id,
      organization_id: c.org,
      mission_id: c.mission,
      provider_id: "provider-test",
      spacecraft_id: craft,
      ground_station_ref: "svb",
      planned_aos: aos,
      planned_los: DateTime.add(aos, 600),
      planned_seconds: 600,
      outcome: "missed",
      cause: "no_acquisition",
      cause_source: "provider",
      owner: "provider"
    })
    |> Repo.insert!()
  end

  defp station_issue!(c) do
    {:ok, _} =
      GroundStationStore.persist_ground_station(
        c.org,
        GroundStation.new(%{
          ground_station_id: "gs-svb",
          mission_id: c.mission,
          display_name: "Svalbard 1",
          code: "SVB1"
        })
      )

    reserve!(c, 41, "gs-svb", "spacecraft-004", 3_600, :confirmed)

    {:ok, _} =
      GroundStations.schedule_station_window(c.scope, c.mission, "gs-svb", %{
        kind: "maintenance",
        starts_at: DateTime.add(c.base, 1_800),
        ends_at: DateTime.add(c.base, 3 * 3_600),
        reason: "Antenna service"
      })
  end

  defp conflict!(c) do
    starts_at = DateTime.add(c.base, 3_600)

    %{
      booking_resolution_id: "br-char",
      organization_id: c.org,
      mission_id: c.mission,
      contact_plan_id: "plan-1",
      contact_plan_version: 1,
      contact_plan_execution_item_id: "item-br-char",
      provider_reservation_id: "res-br-char",
      scheduled_contact_id: "contact-1",
      spacecraft_id: "spacecraft-001",
      ground_station_ref: "svb",
      provider_id: "northlight",
      starts_at: starts_at,
      ends_at: DateTime.add(starts_at, 600),
      action: "booked",
      outcome: "attested",
      note: "Booked by phone",
      actor_document: %{"kind" => "user", "id" => "u1", "name" => "Mira K."}
    }
    |> BookingRow.changeset()
    |> Repo.insert!()
    |> BookingRow.conflict_changeset("contradicts_attestation", %{}, DateTime.add(c.base, -60))
    |> Repo.update!()
  end

  defp reserve!(c, n, station, craft, starts, state) do
    snapshot = %{"ground_station_ref" => station}
    starts_at = DateTime.add(c.base, starts)

    attrs =
      c.reservation
      |> Map.from_struct()
      |> Map.merge(%{
        provider_reservation_id: "char-#{n}",
        provider_contact_ref: nil,
        idempotency_key: "char-key-#{n}",
        scheduled_contact_id: "char-schedule-#{n}",
        spacecraft_id: craft,
        lifecycle_state: state,
        starts_at: starts_at,
        ends_at: DateTime.add(starts_at, 600),
        requested_snapshot_document: snapshot,
        provider_confirmed_snapshot_document: snapshot,
        cadence_accepted_snapshot_document: snapshot
      })

    {:ok, reservation} = ProviderReservations.create_attempt(c.org, attrs)
    reservation
  end

  # -- normalization -----------------------------------------------------------

  @random_keys ~w(episode_id)

  defp normalize(%{} = map, base) do
    Map.new(map, fn
      {key, value} when key in @random_keys and is_binary(value) ->
        {key, "<id>"}

      # The resolution's time is the row's insert time.
      {"resolution", %{"at" => _} = resolution} ->
        {"resolution", normalize(%{resolution | "at" => "<inserted>"}, base)}

      {key, value} ->
        {key, normalize(value, base)}
    end)
  end

  defp normalize(list, base) when is_list(list), do: Enum.map(list, &normalize(&1, base))

  defp normalize(value, base) when is_binary(value) do
    case Regex.run(~r/^(station_window|command_group_fixture|user)_[a-z0-9]+(_\w+)?$/, value) do
      [_, prefix | _] -> "<#{prefix}>"
      nil -> normalize_time(value, base)
    end
  end

  defp normalize(value, _base), do: value

  defp normalize_time(value, base) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> relative(at, value, base)
      _other -> value
    end
  end

  # Fixed instants far from the run keep their text; the rest show as seconds from the base.
  defp relative(at, text, base) do
    seconds = DateTime.diff(at, base, :second)
    if abs(seconds) > 172_800, do: text, else: "T" <> signed(seconds)
  end

  defp signed(n) when n >= 0, do: "+#{n}"
  defp signed(n), do: "#{n}"
end
