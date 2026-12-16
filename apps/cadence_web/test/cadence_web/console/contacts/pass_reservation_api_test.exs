defmodule CadenceWeb.Console.Contacts.PassReservationAPITest do
  @moduledoc "L14 / A11 + A13: the routes answer in the console envelope (the reads' tests cover rows)."
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Contacts.Bookings.ProviderReservationChanges
  alias Cadence.ProviderChangeFixtures
  alias CadenceWeb.TestFixtures

  test "an unknown pass is a 404 problem" do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!(display_name: "Operator")
    TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)

    body =
      user
      |> TestFixtures.member_conn()
      |> get("/api/v1/missions/#{mission.mission_id}/passes/nope/reservation")
      |> json_response(404)

    assert body["error"]["code"] == "pass_not_found"

    body =
      user
      |> TestFixtures.member_conn()
      |> get("/api/v1/missions/#{mission.mission_id}/contacts/nope/record")
      |> json_response(404)

    assert body["error"]["code"] == "contact_not_found"
  end

  test "an automatically expired change stays visible in pass history and reservation audit" do
    fixture =
      ProviderChangeFixtures.setup_contact(%{},
        starts_at: DateTime.add(DateTime.utc_now(), -3600)
      )

    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, fixture.organization, role: :organization_admin)
    id = fixture.reservation.provider_reservation_id
    path = "/api/v1/missions/#{fixture.mission_id}/passes/#{id}"
    conn = TestFixtures.member_conn(user)

    assert {:ok, _reservation} =
             ProviderChangeFixtures.advance(fixture, 2, %{
               "starts_at" => ProviderChangeFixtures.shift(fixture.baseline["starts_at"], 60),
               "ends_at" => ProviderChangeFixtures.shift(fixture.baseline["ends_at"], 60)
             })

    assert {:ok, 1} = ProviderReservationChanges.expire_ended(fixture.organization_id)

    assert %{
             "data" => %{
               "provider_changes" => [
                 %{
                   "id" => change_id,
                   "state" => "expired_undecided",
                   "resolution" => %{
                     "action" => "expired_undecided",
                     "by" => %{"kind" => "system"},
                     "at" => at
                   }
                 }
               ]
             }
           } = conn |> get(path) |> json_response(200)

    assert %{"data" => %{"audit" => %{"entries" => audit}}} =
             conn |> get(path <> "/reservation") |> json_response(200)

    assert Enum.any?(audit, fn entry ->
             entry["action"] == "provider_change.expired_undecided" and
               entry["change_id"] == change_id and entry["recorded_at"] == at
           end)
  end
end
