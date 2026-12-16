defmodule Cadence.Reads.OrganizationAudit.Sources do
  @moduledoc """
  The organization audit's sources: each domain's own records turned into audit events, in the
  order the log has always merged them (a mission's sources in turn, mission by mission, then the
  organization's own sources). `Cadence.Reads.OrganizationAudit.Projection` runs `collect/2` to
  build the Workspace-owned entries table; the screen never calls this module.

  Every event is returned with the mission whose sources produced it (`nil` for the
  organization-level sources), because the screen's `mission_id` filter narrows only the mission
  sources.
  """

  alias Cadence.Data.Alarms
  alias Cadence.Management.Configuration
  alias Cadence.Management.ContactPlanning, as: PlanRecords
  alias Cadence.Management.Dashboards
  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Missions
  alias Cadence.Reads.Administration.PlatformAudit
  alias Cadence.Reads.DataSources.Inventory

  alias Cadence.Reads.OrganizationAudit.{
    AccountEvents,
    CommandEvents,
    ContactEvents,
    DashboardEvents,
    ModelEvents,
    PolicyEvents,
    ProviderAccountEvents,
    SettingsEvents
  }

  @plan_cap 100

  @doc """
  Every source's events for the organization as `{scope_mission_id, event}`. Options: `mission_id`
  (only that mission's sources), `from` and `to` (bound the command and alarm sources).
  """
  @spec collect(binary(), map()) :: [{binary() | nil, map()}]
  def collect(organization_id, opts) do
    missions =
      organization_id
      |> Missions.list_missions()
      |> Enum.filter(&(is_nil(opts[:mission_id]) or &1.mission_id == opts[:mission_id]))

    mission_events =
      Enum.flat_map(missions, fn mission ->
        for event <- mission_events(organization_id, mission, opts),
            do: {mission.mission_id, event}
      end)

    organization_events =
      for event <-
            SettingsEvents.list(organization_id, nil, nil) ++
              access_events(organization_id) ++
              ProviderAccountEvents.list(organization_id) ++
              AccountEvents.list(organization_id) ++
              PlatformAudit.for_organization(organization_id),
          do: {nil, event}

    mission_events ++ organization_events
  end

  defp mission_events(organization_id, mission, opts) do
    ref = %{id: mission.mission_id, name: mission.display_name}
    id = mission.mission_id

    (revision_events(organization_id, id) ++
       SettingsEvents.list(organization_id, id, ref) ++
       CommandEvents.list(organization_id, id, opts) ++
       alarm_events(id, opts) ++
       plan_events(organization_id, id) ++
       PolicyEvents.list(organization_id, id) ++
       ContactEvents.list(organization_id, id) ++
       ModelEvents.list(organization_id, id) ++
       data_events(organization_id, id) ++
       DashboardEvents.list(organization_id, id) ++
       Dashboards.list_config_audit(organization_id, id))
    |> Enum.map(fn event -> %{event | mission: event.mission || ref} end)
  end

  defp revision_events(organization_id, mission_id) do
    organization_id
    |> Configuration.list_revisions(mission_id, limit: 200)
    |> Enum.filter(& &1.applied_at)
    |> Enum.map(fn revision ->
      action =
        if revision.rolls_back_to,
          do: "Rolled back to r#{revision.rolls_back_to}",
          else: "Applied r#{revision.revision} · #{changes(revision.entry_count)}"

      event("config", revision.applied_at, revision.applied_by, action,
        target: %{
          kind: "revision",
          id: Integer.to_string(revision.revision),
          label: "r#{revision.revision}"
        },
        reason: revision.reason
      )
    end)
  end

  defp alarm_events(mission_id, opts) do
    from = opts[:from] || ~U[2000-01-01 00:00:00Z]
    to = opts[:to] || DateTime.utc_now()

    mission_id
    |> Alarms.list_actions(from, to)
    |> Enum.map(fn action ->
      point = action.point_name || "an alarm"

      sentence = "#{alarm_verb(action.kind)} #{point}"

      event("alarms", action.at, actor(action.actor), sentence,
        target: %{kind: "alarm", id: action.episode_id, label: point},
        reason: (action.payload || %{})["note"]
      )
    end)
  end

  defp plan_events(organization_id, mission_id) do
    organization_id
    |> PlanRecords.list_plans(mission_id)
    |> Enum.take(@plan_cap)
    |> Enum.flat_map(fn {plan, _version} ->
      organization_id
      |> PlanRecords.list_plan_approvals(mission_id, plan.contact_plan_id)
      |> Enum.map(fn approval ->
        event(
          "contacts",
          approval.decided_at,
          actor(approval.actor_document) ||
            %{kind: to_string(approval.actor_kind), id: approval.actor_id, name: nil},
          "#{verb(approval.decision)} contact plan v#{approval.contact_plan_version}",
          target: %{kind: "contact_plan", id: plan.contact_plan_id, label: "Contact plan"},
          reason: approval.reason
        )
      end)
    end)
  end

  defp data_events(organization_id, mission_id) do
    organization_id
    |> Inventory.source_events(mission_id, 1, nil)
    |> Map.get(:entries, [])
    |> Enum.filter(&(&1.mission_id == mission_id and is_binary(&1.actor_id)))
    |> Enum.map(fn source_event ->
      event(
        "data",
        source_event.occurred_at,
        %{kind: "user", id: source_event.actor_id, name: nil},
        "#{humanize(source_event.event_type)} data source #{source_event.data_source_id}",
        target: %{
          kind: "data_source",
          id: source_event.data_source_id,
          label: source_event.data_source_id
        }
      )
    end)
  end

  defp alarm_verb("acknowledged"), do: "Acknowledged"
  defp alarm_verb("assigned"), do: "Assigned"
  defp alarm_verb("unassigned"), do: "Unassigned"
  defp alarm_verb("handed_off"), do: "Handed off"
  defp alarm_verb("note"), do: "Added a note to"

  defp humanize(value),
    do: value |> to_string() |> String.replace("_", " ") |> String.capitalize()

  # Who joined, was invited, accepted, had their role changed or was removed, and by whom
  # (Accounts.access_history/1).
  defp access_events(organization_id) do
    %{invitations: invitations, memberships: memberships} =
      Accounts.access_history(organization_id)

    people =
      organization_id
      |> Accounts.ever_member_names(Enum.map(memberships, & &1.user_id))
      |> Map.new(fn {id, {name, _state, _membership}} -> {id, name} end)

    accepted = for i <- invitations, i.accepted_by, into: MapSet.new(), do: i.accepted_by

    Enum.flat_map(invitations, &invitation_events/1) ++
      Enum.flat_map(memberships, &membership_events(&1, people, accepted))
  end

  defp invitation_events(invitation) do
    target = %{kind: "invitation", id: invitation.id, label: invitation.email}

    [
      event(
        "access",
        invitation.sent_at,
        user(invitation.invited_by),
        "Invited #{invitation.email}#{as(invitation.role)}",
        target: target
      ),
      invitation.accepted_at &&
        event(
          "access",
          invitation.accepted_at,
          user(invitation.accepted_by),
          "Accepted the invitation and joined#{as(invitation.role)}",
          target: %{kind: "member", id: invitation.accepted_by, label: invitation.email}
        ),
      invitation.revoked_at &&
        event(
          "access",
          invitation.revoked_at,
          user(invitation.revoked_by),
          "Revoked the invitation for #{invitation.email}",
          target: target
        )
    ]
    |> Enum.reject(&(&1 in [nil, false]))
  end

  defp membership_events(membership, people, accepted) do
    label = Map.get(people, membership.user_id)
    target = %{kind: "member", id: membership.user_id, label: label}

    joined =
      if MapSet.member?(accepted, membership.user_id),
        do: [],
        else: [
          event(
            "access",
            membership.began_at,
            %{kind: "user", id: membership.user_id, name: label},
            "Joined#{as(membership.role)}",
            target: target
          )
        ]

    joined ++
      for %{"at" => %DateTime{} = at} = recorded <- membership.events,
          do:
            event("access", at, user(recorded["by"]), administration(recorded, label),
              target: target
            )
  end

  defp administration(%{"action" => "role_changed", "from" => from, "to" => to}, label) do
    case {role(from), role(to)} do
      {from, to} when is_binary(from) and is_binary(to) ->
        "Changed #{label || "a member"}'s role from #{from} to #{to}"

      _unknown ->
        "Changed #{label || "a member"}'s role"
    end
  end

  defp administration(%{"action" => "removed"}, label),
    do: "Removed #{label || "a member"} from the organization"

  defp administration(%{"action" => action}, _label), do: to_string(action)

  defp user(id) when is_binary(id), do: %{kind: "user", id: id, name: nil}
  defp user(_none), do: nil

  defp event(kind, at, actor, action, opts) do
    %{
      id:
        "#{kind}:#{Keyword.get(opts, :target, %{})[:kind]}:#{Keyword.get(opts, :target, %{})[:id]}:#{DateTime.to_unix(to_utc(at), :microsecond)}",
      at: to_utc(at),
      actor: actor,
      kind: kind,
      action: action,
      target: Keyword.get(opts, :target),
      mission: Keyword.get(opts, :mission),
      reason: Keyword.get(opts, :reason)
    }
  end

  defp actor(%{"actor_kind" => kind} = doc),
    do: %{kind: kind, id: doc["user_id"] || doc["id"], name: doc["name"]}

  defp actor(%{"kind" => kind} = doc),
    do: %{kind: kind, id: doc["id"] || doc["user_id"], name: doc["name"] || doc["display_name"]}

  defp actor(%{kind: _} = actor), do: actor
  defp actor(_none), do: nil

  defp verb(:approved), do: "Approved"
  defp verb(:rejected), do: "Rejected"
  defp verb(decision), do: decision |> to_string() |> String.capitalize()

  defp changes(1), do: "1 change"
  defp changes(n), do: "#{n || 0} changes"

  # The console's words for a role ("org admin", ca-ux: U104/U105). A role it doesn't know drops
  # its words ("Joined", "Changed Mira K.'s role"), never the raw value (ca-ux, U20).
  defp role(role) when role in ["organization_admin", :organization_admin], do: "org admin"
  defp role(role) when role in ["member", :member], do: "member"
  defp role(_unknown), do: nil

  defp as(role) do
    case role(role) do
      nil -> ""
      words -> " as #{words}"
    end
  end

  defp to_utc(%DateTime{} = at), do: at
  defp to_utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
end
