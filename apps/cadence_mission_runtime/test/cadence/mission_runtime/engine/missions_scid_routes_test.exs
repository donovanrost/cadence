defmodule Cadence.MissionRuntime.Engine.MissionsScidRoutesTest do
  @moduledoc """
  `Missions.update_scid_routes/2`: the mission holds the newest `ScidRoutesBasis` control pushed, an
  unchanged or older one changes nothing, and a basis for another mission or organization is
  refused. Data tests build the contracts directly, with no control and no management.
  """
  use ExUnit.Case, async: false

  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.MissionAdmission
  alias Cadence.MissionRuntime.Engine.MissionRuntime
  alias Cadence.MissionRuntime.MissionGenerations
  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis
  alias Cadence.MissionRuntime.Protocol.Contracts.UpdateScidRoutes

  setup do
    mission = "mission-scid-push-#{System.unique_integer([:positive])}"
    on_exit(fn -> Engine.stop_mission(mission) end)
    %{mission: mission, namespace: ProcessNamespace.default()}
  end

  defp update(mission, scid, issued_at, org \\ "org") do
    {:ok, basis} =
      ScidRoutesBasis.new(org, mission, issued_at, %{"e1" => ScidRoutes.new("e1", "sc", scid, [])})

    %UpdateScidRoutes{request_id: "r", organization_id: org, mission_id: mission, basis: basis}
  end

  defp held(c) do
    c.namespace
    |> MissionRuntime.admission_name(c.mission)
    |> MissionAdmission.scid_routes("e1")
  end

  test "the mission keeps the newest basis; an equal or older one changes nothing", c do
    now = DateTime.utc_now()

    assert {:ok, :newer} =
             MissionGenerations.update_scid_routes(c.namespace, update(c.mission, 7, now))

    assert held(c).own_scid == 7

    assert {:ok, :unchanged} =
             MissionGenerations.update_scid_routes(
               c.namespace,
               update(c.mission, 7, DateTime.add(now, 9))
             )

    assert {:ok, :older} =
             MissionGenerations.update_scid_routes(
               c.namespace,
               update(c.mission, 9, DateTime.add(now, -9))
             )

    assert held(c).own_scid == 7

    assert {:ok, :newer} =
             MissionGenerations.update_scid_routes(
               c.namespace,
               update(c.mission, 11, DateTime.add(now, 9))
             )

    assert held(c).own_scid == 11
  end

  test "a basis for another mission or organization is refused", c do
    other = %{update(c.mission, 7, DateTime.utc_now()) | mission_id: "another-mission"}

    assert {:error, :scid_routes_scope_mismatch} =
             MissionGenerations.update_scid_routes(c.namespace, other)

    other = %{update(c.mission, 7, DateTime.utc_now()) | organization_id: "another-org"}

    assert {:error, :scid_routes_scope_mismatch} =
             MissionGenerations.update_scid_routes(c.namespace, other)
  end

  test "an endpoint the basis does not name checks nothing", c do
    {:ok, :newer} =
      MissionGenerations.update_scid_routes(c.namespace, update(c.mission, 7, DateTime.utc_now()))

    refute c.namespace
           |> MissionRuntime.admission_name(c.mission)
           |> MissionAdmission.scid_routes("elsewhere")
           |> ScidRoutes.checks?()
  end
end
