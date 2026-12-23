defmodule Cadence.Workspace.OrganizationAudit.AccessEvents do
  @moduledoc """
  Who joined, was invited, accepted, had their role changed or was removed, and by whom, for the
  organization audit (`kind: "access"`). Owned by Platform (`Accounts.access_history/1`).
  """

  @behaviour Cadence.Contribution.Audit.Source

  alias Cadence.Contribution.Audit.Event
  alias Cadence.Platform.Accounts

  @impl true
  def entries_since(organization_id, :organization, since),
    do: access_events(organization_id, since)

  def entries_since(_organization_id, {:missions, _mission_ids}, _since), do: []

  # Who joined, was invited, accepted, had their role changed or was removed, and by whom
  # (Accounts.access_history/1).
  defp access_events(organization_id, since) do
    %{invitations: invitations, memberships: memberships} =
      Accounts.access_history(organization_id, since)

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
      Event.new(
        "access",
        invitation.sent_at,
        Event.user(invitation.invited_by),
        "Invited #{invitation.email}#{as(invitation.role)}",
        target: target
      ),
      invitation.accepted_at &&
        Event.new(
          "access",
          invitation.accepted_at,
          Event.user(invitation.accepted_by),
          "Accepted the invitation and joined#{as(invitation.role)}",
          target: %{kind: "member", id: invitation.accepted_by, label: invitation.email}
        ),
      invitation.revoked_at &&
        Event.new(
          "access",
          invitation.revoked_at,
          Event.user(invitation.revoked_by),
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
          Event.new(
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
            Event.new("access", at, Event.user(recorded["by"]), administration(recorded, label),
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
end
