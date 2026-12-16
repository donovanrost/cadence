defmodule Cadence.Reads.OrganizationAudit do
  @moduledoc """
  AU1, the organization audit log: who did what, newest first, with server-made action sentences.

  The screen is one statement over the Workspace-owned `reads.organization_audit_entries`
  (`OrganizationAudit.Projection`), which is built from each domain's own records
  (`OrganizationAudit.Sources`: `config`, `commanding`, `access`, `alarms`, `contacts`, `data`,
  `provider_accounts`, `account` and `platform`). Actors are named here, once, per page, under the
  organization's own Audit rule. `sources.missing` is empty; it stays so the console can say when a
  source is absent.
  """

  alias Cadence.Platform.Accounts
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Missions
  alias Cadence.Reads.OrganizationAudit.{Projection, Sources}

  @included ~w(config commanding access alarms contacts data provider_accounts account platform)
  @missing []

  @doc "The event kinds the log can contain (the `kinds` filter's values)."
  @spec kinds() :: [String.t()]
  def kinds, do: @included

  @doc """
  Options: `from`, `to` (DateTimes), `actor_id`, `mission_id`, `kinds` (list), `limit`,
  `offset`.
  """
  @spec list(binary(), map()) :: map()
  def list(organization_id, opts) do
    :ok = Projection.ensure_fresh(organization_id)
    {page, more?} = Projection.page(organization_id, opts)
    names = mission_names(organization_id, page)

    %{
      events: page |> Enum.map(&live_mission(&1, names)) |> named(organization_id),
      sources: %{included: @included, missing: @missing},
      next_offset: if(more?, do: opts.offset + length(page))
    }
  end

  @doc false
  # S5b: the request-time merge the projection replaced; removed once the projection is pinned.
  def list_by_merge(organization_id, opts) do
    events =
      organization_id
      |> Sources.collect(opts)
      |> Enum.map(&elem(&1, 1))
      |> Enum.filter(&keep?(&1, opts))
      |> Enum.sort_by(& &1.at, {:desc, DateTime})

    page = events |> Enum.drop(opts.offset) |> Enum.take(opts.limit) |> named(organization_id)
    next = opts.offset + length(page)

    %{
      events: page,
      sources: %{included: @included, missing: @missing},
      next_offset: if(next < length(events), do: next)
    }
  end

  defp keep?(event, opts) do
    in_window?(event.at, opts[:from], opts[:to]) and
      (is_nil(opts[:actor_id]) or (event.actor || %{})[:id] == opts[:actor_id]) and
      (opts[:kinds] in [nil, []] or event.kind in opts[:kinds])
  end

  defp in_window?(at, from, to),
    do:
      (is_nil(from) or not DateTime.before?(at, from)) and
        (is_nil(to) or DateTime.before?(at, to))

  # An event of a mission's own sources names its mission as the organization names it now.
  defp mission_names(organization_id, page) do
    if Enum.any?(page, &Map.get(&1, :mission_live?)),
      do: Map.new(Missions.list_missions(organization_id), &{&1.mission_id, &1.display_name}),
      else: %{}
  end

  defp live_mission(%{mission_live?: true, mission: %{id: id} = mission} = event, names),
    do: event |> Map.delete(:mission_live?) |> Map.put(:mission, %{mission | name: names[id]})

  defp live_mission(event, _names), do: Map.delete(event, :mission_live?)

  # #470: every actor on the page is named here, once, by the organization's own Audit rule
  # (setup.md C1 and its exception, OK'd by ca-security, ux and lead): a current member by their
  # display name (nil without one) with their id; a former member by their display name, with
  # no id; anyone else, a platform admin included, as {user, nil, nil}. A service by its live row in this
  # organization; another's as {service, nil, nil}. A name stored in an actor document is never
  # used for a person or a service (it can be an email from before #466/#471). Other kinds
  # (Cadence's own) keep theirs.
  @doc false
  def named(events, organization_id) do
    actors = Enum.map(events, & &1.actor)
    members = for %{target: %{kind: "member", id: id}} when is_binary(id) <- events, do: id
    users = Accounts.ever_member_names(organization_id, actor_ids(actors, "user") ++ members)
    services = Auth.organization_service_identities(organization_id, actor_ids(actors, "service"))

    Enum.map(events, fn event ->
      %{event | actor: name(event.actor, users, services)}
      |> without_former_id(users, organization_id)
    end)
  end

  # A former member's id isn't sent anywhere in the Audit (ca-security, #523): not as an actor,
  # not as a membership row's target, and not inside the event's id, which gets an opaque key.
  defp without_former_id(%{target: %{kind: "member", id: id} = target} = event, users, org)
       when is_binary(id) do
    case Map.get(users, id) do
      {_name, :active, _membership} ->
        event

      former_or_unknown ->
        key = opaque(org, former_or_unknown)

        %{
          event
          | target: %{target | id: nil},
            id: String.replace(event.id, ":member:#{id}:", ":member:#{key}:")
        }
    end
  end

  defp without_former_id(event, _users, _org), do: event

  # Keyed by the organization and the membership row's own id, never the user id, so no id held
  # elsewhere matches it; unique per membership by construction (api-ops, ca-security).
  defp opaque(org, {_name, _state, membership_id}),
    do:
      :crypto.hash(:sha256, "audit-member:#{org}:#{membership_id}")
      |> Base.url_encode64(padding: false)
      |> binary_part(0, 16)

  defp opaque(_org, nil), do: "unknown"

  defp actor_ids(actors, kind),
    do: for(%{kind: ^kind, id: id} when is_binary(id) <- actors, uniq: true, do: id)

  defp name(%{kind: "user", id: id} = actor, users, _services) when is_binary(id) do
    case Map.fetch(users, id) do
      {:ok, {name, :active, _membership}} -> %{actor | name: name}
      # A former member is named, without their id (ca-security, #523).
      {:ok, {name, :former, _membership}} -> %{actor | id: nil, name: name}
      :error -> %{actor | id: nil, name: nil}
    end
  end

  defp name(%{kind: "service", id: id} = actor, _users, services) when is_binary(id) do
    case Map.fetch(services, id) do
      {:ok, name} -> %{actor | name: name}
      :error -> %{actor | id: nil, name: nil}
    end
  end

  defp name(%{kind: kind} = actor, _users, _services) when kind in ["user", "service"],
    do: %{actor | id: nil, name: nil}

  defp name(actor, _users, _services), do: actor
end
