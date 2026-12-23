defmodule CadenceWeb.Scaling.PassResultsCloseOutScalingTest do
  @moduledoc """
  R121 (QA-MS304): the pass-results close-out sweep (`PassResults.close_out/2`, what
  `PassResultsCloseOut` runs every 60 s per organization) is one statement, and it reads the
  passes still to close out, not the mission's closed history (4 vs 40 closed results). The plan
  behind it (an anti-join, not a `NOT IN` list that outgrows `work_mem`) is proven at tens of
  thousands of rows by `Cadence.Contacts.Settlement.PassResultsCloseOutTest`.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Contacts.Settlement.PassResults
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  defmodule SilentClient do
    @moduledoc false
  end

  setup_all do
    %{history: Scaling.worlds(&world/1)}
  end

  # `history` completed reservations with a closed result each, and one canceled reservation
  # whose result is still to be written.
  defp world(history) do
    world = ScalingWorlds.mission(spacecraft: 4, history: max(history, 2))
    org = world.org.organization_id
    mission = world.mission.mission_id
    craft = hd(world.spacecraft).spacecraft_id
    tag = "closeout-#{mission}"

    Repo.query!(
      """
      INSERT INTO ground_network.mission_providers
        (provider_id, organization_id, mission_id, version, lifecycle_state, display_name,
         provider_type, client_key, base_url, credential_ref, environment_ref, inserted_at,
         updated_at)
      VALUES ('provider-closeout', $1, $2, 1, 'active', 'Closeout provider', 'simulated',
              'closeout', 'http://localhost', 'cred', 'env', now() AT TIME ZONE 'utc',
              now() AT TIME ZONE 'utc')
      """,
      [org, mission]
    )

    Repo.query!(
      """
      INSERT INTO ground_network.comms_transports
        (transport_id, organization_id, mission_id, version, lifecycle_state, display_name,
         transport_kind, direction_capability, adapter_key, inserted_at)
      VALUES ('transport-closeout', $1, $2, 1, 'active', 'Closeout transport', 'provider_managed',
              'downlink', 'closeout', now() AT TIME ZONE 'utc')
      """,
      [org, mission]
    )

    Repo.query!(
      """
      INSERT INTO contacts.provider_reservations
        (provider_reservation_id, organization_id, mission_id, provider_profile_id,
         provider_profile_version, scheduled_contact_id, provider_opportunity_ref,
         idempotency_key, lifecycle_state, spacecraft_id, provider_spacecraft_ref, provider_id,
         provider_version, transport_id, transport_version, pass_phase, delivery_state, starts_at,
         ends_at, pass_closed_at, inserted_at, updated_at)
      SELECT $1 || '-' || n, $2, $3, 'profile-closeout', 1, 'scheduled-' || $1 || '-' || n,
             'opportunity-' || n, 'key-' || $1 || '-' || n,
             CASE WHEN n = 0 THEN 'canceled' ELSE 'completed' END, $4, 'ref-' || n,
             'provider-closeout', 1, 'transport-closeout', 1, 'scheduled', 'pending',
             now() AT TIME ZONE 'utc' - interval '5 days' - n * interval '15 minutes',
             now() AT TIME ZONE 'utc' - interval '5 days' - n * interval '15 minutes'
               + interval '10 minutes',
             CASE WHEN n = 0 THEN NULL ELSE now() AT TIME ZONE 'utc' - interval '5 days' END,
             now() AT TIME ZONE 'utc', now() AT TIME ZONE 'utc'
      FROM generate_series(0, $5::int) AS g(n)
      """,
      [tag, org, mission, craft, history]
    )

    Repo.query!(
      """
      INSERT INTO contacts.contact_pass_results
        (provider_reservation_id, organization_id, mission_id, provider_id, spacecraft_id,
         planned_aos, planned_los, planned_seconds, outcome, closed_at, inserted_at, updated_at)
      SELECT provider_reservation_id, organization_id, mission_id, provider_id, spacecraft_id,
             starts_at, ends_at, 600, 'realized', ends_at, inserted_at, updated_at
      FROM contacts.provider_reservations
      WHERE mission_id = $1 AND lifecycle_state = 'completed'
        AND provider_reservation_id LIKE $2
      """,
      [mission, tag <> "-%"]
    )

    world
  end

  test "PassResults.close_out reads the passes to close, whatever the closed history", ctx do
    Scaling.assert_scales(
      ctx.history,
      [endpoint: "PassResults.close_out", quantity: :history],
      fn world ->
        # Each run closes the one pass out afresh.
        Repo.query!(
          "DELETE FROM contacts.contact_pass_results WHERE provider_reservation_id LIKE $1",
          [
            "closeout-#{world.mission.mission_id}-0"
          ]
        )

        Repo.query!(
          "UPDATE contacts.provider_reservations SET pass_closed_at = NULL WHERE provider_reservation_id = $1",
          ["closeout-#{world.mission.mission_id}-0"]
        )

        Scaling.block(fn ->
          result = PassResults.close_out(world.org.organization_id, client: SilentClient)
          assert result == %{recorded: 1}
          result
        end)
      end
    )
  end
end
