defmodule CadenceWeb.Console.Attention.IngressBackpressureAPITest do
  @moduledoc """
  The ingress_backpressure attention source over HTTP (DECISIONS #83, ux U47): only dropped frames
  (lost telemetry) are acknowledged, as the signed-in operator; a filling buffer clears itself.
  The console calls `MissionRuntime.Ingress` for the write (Z1w), so the authorization and the dispatch are
  asserted here.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.MissionRuntime.Engine.IngressBackpressureMonitor
  alias Cadence.MissionRuntime.Ingress.ReceiveBackpressure
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!(display_name: "Mira K.")
    TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    suffix = Integer.to_string(System.unique_integer([:positive]))

    %{
      conn: TestFixtures.member_conn(user),
      user: user,
      mission: mission.mission_id,
      contact: "contact-bp-" <> suffix,
      binding: "binding-bp-" <> suffix,
      base: "/api/v1/missions/#{mission.mission_id}/attention/ingress_backpressure/"
    }
  end

  test "dropped frames are acknowledged by the signed-in user, once", c do
    for _drop <- 1..3 do
      ReceiveBackpressure.on_full(
        false,
        %{
          mission_id: c.mission,
          realized_contact_id: c.contact,
          provider_binding_id: c.binding,
          buffer: :executor
        },
        48
      )
    end

    :ok = IngressBackpressureMonitor.sample_now()
    id = "frames_dropped:#{c.contact}:#{c.binding}"

    assert %{"data" => %{"state" => "acknowledged", "acknowledged_by" => by}} =
             c.conn |> post(c.base <> id <> "/acknowledge") |> json_response(200)

    assert by["id"] == c.user.user_id

    assert %{"error" => %{"code" => "attention_item_not_found"}} =
             c.conn |> post(c.base <> id <> "/acknowledge") |> json_response(404)
  end

  test "a filling buffer and a malformed id are not acknowledgeable; there is no resolve", c do
    for id <- ["journal_near_full:#{c.contact}:#{c.binding}", "journal_disk", "x"] do
      assert %{"error" => %{"code" => "attention_item_not_found"}} =
               c.conn |> post(c.base <> id <> "/acknowledge") |> json_response(404)
    end

    assert %{"error" => %{"code" => "attention_item_not_found"}} =
             c.conn
             |> post(c.base <> "frames_dropped:#{c.contact}:#{c.binding}/resolve", %{
               "action_text" => "x"
             })
             |> json_response(404)
  end
end
