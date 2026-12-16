# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Telemetry.LimitBandsTest do
  @moduledoc """
  #1127: the bands of a point over a window, from the monitoring rules in force over time. A real
  fleet mission whose generations change the limit on HEALTH.mode: the bands split exactly at each
  generation's `applied_at`, a rule change is a band change at that instant, a generation that
  leaves the bands alone doesn't split them, and the number of statements doesn't grow with the
  generations.
  """
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  import Ecto.Query

  alias Cadence.Platform.Repo
  alias Cadence.RelayMissionFixture, as: Mission
  alias Cadence.Telemetry.LimitBands
  alias Cadence.Telemetry.LimitViews

  @point "HEALTH.mode"

  setup do
    Mission.setup!()
  end

  defp receipts(c) do
    Repo.all(
      from(r in "mission_generation_receipts",
        prefix: "control",
        where: r.mission_id == ^c.mission.mission_id,
        order_by: [asc: r.applied_at, asc: r.generation],
        select: type(r.applied_at, :utc_datetime_usec)
      )
    )
  end

  defp bands(c, opts \\ []) do
    LimitBands.load(
      c.org,
      c.mission.mission_id,
      @point,
      Keyword.merge(
        [
          from_time: ~U[2026-01-01 00:00:00Z],
          to_time: DateTime.add(DateTime.utc_now(), 3600),
          spacecraft_id: c.origin.spacecraft_id
        ],
        opts
      )
    )
  end

  defp default_bands(result), do: Enum.filter(result.intervals, &(&1.limit_set_name == "DEFAULT"))

  test "the first generation's rule is a band from its applied_at, open-ended", c do
    [applied_at] = receipts(c) |> Enum.take(-1)

    assert %{intervals: [interval], reasons: [], truncated?: false} = bands(c)
    assert interval.thresholds == %{"yellow_high" => 5, "red_high" => 20}
    assert interval.scope in [:mission, :spacecraft]
    assert interval.from == applied_at
    assert interval.to == nil
    assert is_binary(interval.revision_id)
    assert interval.unrepresented == 0
  end

  test "a changed rule is a band change at the next generation's applied_at, exactly", c do
    Mission.change_limits!(c, "Wider", Mission.limits_yaml(8, 30))
    [_first, first_changed | _] = Enum.reverse(receipts(c))
    [changed_at] = [hd(Enum.reverse(receipts(c)))]

    assert [old, new] = bands(c) |> default_bands()
    assert old.thresholds == %{"yellow_high" => 5, "red_high" => 20}
    assert new.thresholds == %{"yellow_high" => 8, "red_high" => 30}

    # Half-open at the boundary: the old rule holds until applied_at, the new from it.
    assert old.to == changed_at
    assert new.from == changed_at
    assert new.to == nil
    assert first_changed != changed_at

    # At exactly applied_at the new generation is in force; a window ending a microsecond before
    # it sees only the old.
    before = DateTime.add(changed_at, -1, :microsecond)
    assert [only_old] = bands(c, to_time: before) |> default_bands()
    assert only_old.thresholds == %{"yellow_high" => 5, "red_high" => 20}
    assert only_old.to == nil

    # A window that starts after the change sees only the new, from its own applied_at (not clamped).
    assert [only_new] =
             bands(c, from_time: DateTime.add(changed_at, 1, :second)) |> default_bands()

    assert only_new.thresholds == %{"yellow_high" => 8, "red_high" => 30}
    assert only_new.from == changed_at
  end

  test "a generation that leaves the bands alone doesn't split them", c do
    # A different revision with the same limits: the generation changes, the bands don't.
    Mission.change_limits!(c, "Same limits again", Mission.limits_yaml(5, 20))

    assert [one] = bands(c) |> default_bands()
    assert one.thresholds == %{"yellow_high" => 5, "red_high" => 20}
    assert one.to == nil
    assert length(receipts(c)) >= 2
  end

  test "a revision with no limits ends the band at its generation", c do
    Mission.change_limits!(c, "No limits", Mission.unlimited_yaml())
    changed_at = c |> receipts() |> List.last()

    assert [old] = bands(c) |> default_bands()
    assert old.to == changed_at
  end

  test "the mission-wide read (no spacecraft) returns the mission's entries", c do
    assert %{intervals: [interval]} = bands(c, spacecraft_id: nil)
    assert interval.thresholds == %{"yellow_high" => 5, "red_high" => 20}
  end

  test "a window with no generation in force says so", c do
    assert %{intervals: [], reasons: [:no_generation_in_force]} =
             bands(c, from_time: ~U[2000-01-01 00:00:00Z], to_time: ~U[2000-01-02 00:00:00Z])
  end

  test "a point no rule monitors has no bands", c do
    assert %{intervals: []} =
             LimitBands.load(c.org, c.mission.mission_id, "HEALTH.nothing",
               from_time: ~U[2026-01-01 00:00:00Z],
               spacecraft_id: c.origin.spacecraft_id
             )
  end

  test "definition_intervals wraps the bands for the console and the dashboards", c do
    assert [interval] =
             LimitViews.definition_intervals(c.org, c.mission.mission_id, @point,
               from_time: ~U[2026-01-01 00:00:00Z],
               spacecraft_id: c.origin.spacecraft_id
             )

    assert interval.event_type == :monitoring_rule
    assert interval.limit_set_name == "DEFAULT"
    assert interval.thresholds == %{"yellow_high" => 5, "red_high" => 20}
    assert interval.limit_definition_version == nil
    assert interval.complete?

    # The dashboards pass receipt times and no spacecraft.
    assert [_] =
             LimitViews.definition_intervals(c.org, c.mission.mission_id, @point,
               from_receipt_time: ~U[2026-01-01 00:00:00Z]
             )

    # A replay runs a binding set, not the generations.
    assert [] =
             LimitViews.definition_intervals(c.org, c.mission.mission_id, @point,
               replay_run_id: "run-1",
               spacecraft_id: c.origin.spacecraft_id
             )
  end

  test "the statements don't grow with the generations", c do
    _warm = bands(c)
    one = statements(fn -> bands(c) end)

    Mission.change_limits!(c, "Second", Mission.limits_yaml(8, 30))
    Mission.change_limits!(c, "Third", Mission.limits_yaml(9, 40))
    Mission.change_limits!(c, "Fourth", Mission.limits_yaml(10, 50))
    _warm = bands(c)
    four = statements(fn -> bands(c) end)

    assert length(default_bands(bands(c))) == 4
    assert four == one
  end

  defp statements(fun) do
    parent = self()
    ref = make_ref()

    :telemetry.attach(
      {__MODULE__, ref},
      [:cadence, :repo, :query],
      fn _event, _measurements, _metadata, _config -> send(parent, {ref, :query}) end,
      nil
    )

    fun.()
    :telemetry.detach({__MODULE__, ref})
    count(ref, 0)
  end

  defp count(ref, n) do
    receive do
      {^ref, :query} -> count(ref, n + 1)
    after
      0 -> n
    end
  end
end
