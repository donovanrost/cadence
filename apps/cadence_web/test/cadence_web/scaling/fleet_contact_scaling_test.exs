defmodule CadenceWeb.Scaling.FleetContactScalingTest do
  @moduledoc """
  R104 (QA-7302): `GET /fleet` reads contact facts (next AOS, last LOS) for the page's spacecraft,
  not for the fleet. Every spacecraft of the world has a booked pass behind it (it ended) and one
  ahead; at 12 and at 40 spacecraft a page of 5 costs the same statements and returns the same
  rows. The in-contact set the counts and the contact filter need is one aggregate over the
  mission's reservations, so it follows the spacecraft in contact, not the fleet.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.CommandGroupFixtures
  alias Cadence.Contacts.ReservationContactSummary
  alias CadenceWeb.ScalingWorlds

  @limit 5

  setup_all do
    %{booked: Scaling.worlds(&booked_world/1, sizes: {12, 40})}
  end

  defp booked_world(n) do
    world = ScalingWorlds.mission(spacecraft: n)
    now = DateTime.utc_now()

    specs =
      for %{spacecraft_id: id} <- world.spacecraft,
          at <- [DateTime.add(now, -4 * 3_600), DateTime.add(now, 3_600)],
          do: {id, at}

    CommandGroupFixtures.commandable_passes!(
      world.org.organization_id,
      world.mission.mission_id,
      specs
    )

    world
  end

  for {label, query} <- [{"a page", ""}, {"the in-contact filter", "&contact=in_contact"}] do
    test "GET /fleet?limit=5 with #{label} costs the same at 12 and at 40 booked spacecraft",
         ctx do
      Scaling.assert_scales(
        ctx.booked,
        [endpoint: "GET /fleet [limit=5 booked #{unquote(label)}]", class: :constant],
        fn world -> get(world.conn, world.base <> "/fleet?limit=#{@limit}" <> unquote(query)) end
      )
    end
  end

  test "GET /counts costs the same at 12 and at 40 booked spacecraft", ctx do
    Scaling.assert_scales(
      ctx.booked,
      [endpoint: "GET /counts [booked]", class: :constant],
      fn world -> get(world.conn, world.base <> "/counts") end
    )
  end

  test "GET /counts reports the craft in contact exactly as the full contact summary does", ctx do
    world = ctx.booked.large
    now = DateTime.utc_now()
    org = world.org.organization_id
    mission = world.mission.mission_id

    expected =
      org
      |> ReservationContactSummary.contact_summary(mission, now)
      |> Map.fetch!(:by_spacecraft)
      |> Enum.count(fn {_id, facts} -> facts.in_contact end)

    conn = get(world.conn, world.base <> "/counts")
    assert json_response(conn, 200)["data"]["contacts"] == %{"in_contact" => expected}
  end

  test "the page's rows carry their next AOS and last LOS", ctx do
    conn = get(ctx.booked.large.conn, ctx.booked.large.base <> "/fleet?limit=#{@limit}")
    rows = json_response(conn, 200)["data"]["spacecraft"]
    assert length(rows) == @limit
    assert Enum.all?(rows, &(&1["next_aos_at"] && &1["last_los_at"]))
  end
end
