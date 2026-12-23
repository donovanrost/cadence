defmodule CadenceWeb.ScalingAuditWorlds do
  @moduledoc """
  The world the organization audit scaling test measures (R88): one organization of `missions`
  missions, and an admin member to read its audit.
  """

  alias Cadence.Commanding.Queue.CommandRequestRow
  alias Cadence.Commanding.Queue.Groups.{CommandGroupEventRow, CommandGroupRow}
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo
  alias CadenceWeb.TestFixtures

  @doc """
  One organization with `missions` missions, each with one spacecraft and one command group whose
  records every commanding line needs a lookup for (an operator-canceled member, a release into a
  contact, a fold of Cadence's own cancels).
  """
  @spec organization(pos_integer()) :: map()
  def organization(missions) do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org, role: :organization_admin)

    for _ <- 1..missions do
      mission = TestFixtures.persist_mission!(org)
      TestFixtures.persist_spacecraft!(mission)
      commanding!(org.organization_id, mission.mission_id)
    end

    %{
      conn: TestFixtures.member_conn(user),
      org: org,
      user: user,
      base: "/api/v1/organizations/#{org.organization_id}"
    }
  end

  defp commanding!(org, mission) do
    now = DateTime.utc_now()
    group = "group-#{mission}"
    doc = &JsonDocument.wrap_value/1

    Repo.insert_all(CommandGroupRow, [
      %{
        command_group_id: group,
        organization_id: org,
        mission_id: mission,
        state: "queued",
        title: "Mode change",
        requested_at: now,
        resolved_at: now,
        member_count: 2,
        commands_document: doc.([%{"name" => "SET_MODE", "command_id" => "c1", "position" => 0}]),
        targets_document: doc.([%{"spacecraft_id" => "sc-1"}]),
        inserted_at: now,
        updated_at: now
      }
    ])

    payloads = [
      {"submitted", %{}},
      {"member_canceled", %{"command_request_id" => "member-#{mission}"}},
      {"released_on_contact", %{"realized_contact_id" => "contact-#{mission}"}}
    ]

    Repo.insert_all(
      CommandGroupEventRow,
      for {kind, payload} <- payloads do
        %{
          event_id: "event-#{kind}-#{mission}",
          command_group_id: group,
          organization_id: org,
          mission_id: mission,
          kind: kind,
          actor_document: doc.(%{"kind" => "user", "id" => "u1", "name" => "U"}),
          at: now,
          payload_document: doc.(payload)
        }
      end
    )

    cancellation = %{
      "cancellation" => %{
        "reason" => "spacecraft_archived",
        "actor" => %{"actor_kind" => "system", "id" => "cadence"},
        "at" => DateTime.to_iso8601(now)
      }
    }

    Repo.insert_all(
      CommandRequestRow,
      for i <- 0..1 do
        %{
          command_request_id: if(i == 0, do: "member-#{mission}", else: "fold-#{mission}"),
          organization_id: org,
          mission_id: mission,
          source_endpoint_ref: "ep-#{mission}",
          mission_model_revision_id: "model-1",
          command_id: "c1",
          command_name: "SET_MODE",
          lifecycle_state: "canceled",
          requested_at: now,
          command_group_id: group,
          group_target_index: i,
          group_position: 0,
          metadata_document: doc.(cancellation),
          inserted_at: now,
          updated_at: now
        }
      end
    )
  end
end
