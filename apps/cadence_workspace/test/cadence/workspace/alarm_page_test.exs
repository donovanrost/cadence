defmodule Cadence.Workspace.AlarmPageTest do
  @moduledoc """
  QA-5003: the alarm episodes screen's read carries each craft's plane and contact facts, so the
  console reads no fleet page for them. The tracked facts are pinned against `contact_summary/3`
  in `Cadence.Contacts.ReservationContactSummaryTest`; here the composition: a mission that tracks
  no reservations says "not tracked" (null), never "not in contact", and an alarm without a
  craft stays without one.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Telemetry.Alarms.Episodes
  alias Cadence.Workspace.AlarmPage

  setup do
    %{organization_id: org, mission_id: mission} = configuration_mission("alarmpage")
    %{org: org, mission: mission, scope: member_scope(org, :member, "Alice")}
  end

  test "an episode's craft carries plane and null contact facts when contacts are not tracked",
       ctx do
    {:ok, sc} =
      SpacecraftStore.persist_spacecraft(
        ctx.org,
        Spacecraft.new(%{
          mission_id: ctx.mission,
          display_name: "EARENDIL-312",
          scid: 312,
          metadata: %{"plane" => 4}
        })
      )

    observe(ctx, sc.spacecraft_id, "VBAT/a")
    observe(ctx, nil, "MISSION/b")

    assert {:ok, %{episodes: episodes}} = AlarmPage.list(ctx.scope, ctx.mission, %{})

    assert [craft] = for(%{spacecraft: %{} = craft} <- episodes, do: craft)

    assert %{name: "EARENDIL-312", scid: 312, plane: 4, in_contact: nil, next_aos_at: nil} = craft
    assert Enum.any?(episodes, &is_nil(&1.spacecraft))

    [one] = Enum.filter(episodes, & &1.spacecraft)

    assert {:ok, %{spacecraft: %{plane: 4, in_contact: nil}}} =
             AlarmPage.get(ctx.scope, ctx.mission, one.id)
  end

  defp observe(ctx, spacecraft_id, subject) do
    at = DateTime.utc_now()

    {:ok, _} =
      Episodes.observe(Repo, %{
        source: "catalog_monitoring",
        organization_id: ctx.org,
        mission_id: ctx.mission,
        spacecraft_id: spacecraft_id,
        subject_key: subject,
        parameter_ref: "VBAT",
        point_name: "VBAT",
        level: :critical,
        source_state: "critical",
        value: 23.1,
        observed_at: at,
        evaluated_at: at,
        ref: "ref-#{subject}"
      })
  end
end
