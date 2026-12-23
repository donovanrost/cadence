defmodule Cadence.Contacts.ContactStartAttention do
  @moduledoc """
  The `contact_start` source of the mission attention read (ux U45): a scheduled pass whose
  runtime failed to start, so a lost pass is never silent (P9CS night, 11-14: four earlier passes
  were lost this way without a trace).

  Conflict `not_started` while the pass's window is open: Cadence retries by itself (`retry`
  `"automatic"`) on every reconcile and the moment the pass holding the station listener ends;
  the item resolves (`resolved_by` system, action `started`) when it starts. Conflict `missed`
  once the window ended without a start: it stays until an operator marks it as seen
  (`acknowledge/3`, action `acknowledged`).

  `reason` is one of `ContactStartFailure.reasons/0`; for `listener_in_use`, `holder` is the pass
  holding the listener; for `listen_endpoint_claimed`, `listen_port`, `transport_id` and
  `transport_name` say
  which transport's port another mission listens on (never which mission); for
  `transport_archived`, the archived transport. Pass fields as `contact_settlement`'s.

  A pass that couldn't be realized (no run exists; `RealizationFailure`) is listed too, anchored
  on its booking with `realized_contact_id` null (`ContactStartAttention.Unrealized`).
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  import Ecto.Query

  alias Cadence.Attention.Issues.Contracts.Action
  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Contacts.AttentionIssue
  alias Cadence.Contacts.Schedule.ContactStore.RealizedContactRow
  alias Cadence.Contacts.Settlement

  alias Cadence.Contacts.Schedule.Contracts.{
    RealizedContact,
    ScheduledContact
  }

  alias Cadence.Contacts.ContactStartAttention.{Passes, Unrealized}
  alias Cadence.GroundNetwork.LinkProfiles, as: ManagementContacts
  alias Cadence.Platform.Repo

  @source "contact_start"
  @epoch ~U[1970-01-01 00:00:00Z]

  @impl true
  def source, do: @source

  @impl true
  def actions,
    do: [
      %Action{name: :acknowledge}
    ]

  @impl true
  def issues(%Query{} = query),
    do: AttentionIssue.build(__MODULE__, items(query.organization_id, query.mission_id), query)

  @impl true
  def outcome(:acknowledge, %Query{} = query, _before, %{contact: contact, actor: actor, at: at}) do
    item = resolved_item(contact, query.organization_id, query.mission_id, actor, at)
    {:ok, AttentionIssue.present(__MODULE__, item, query)}
  end

  # U45: P1 while Cadence is still trying to start the pass; P2 once it's missed. Lost at LOS.
  def rank(item, _now) do
    p1? = item.conflict == "not_started"
    {if(p1?, do: 1, else: 2), AttentionIssue.state(p1?), Map.get(item, :ends_at)}
  end

  @impl true
  def pass_attached?, do: true

  @impl true
  def pass_issues_for(%Query{} = query, %{scheduled_contact_ids: contact_ids}),
    do:
      AttentionIssue.build(
        __MODULE__,
        items(query.organization_id, query.mission_id, contact_ids),
        query
      )

  @doc """
  The open items of the mission, or, given `contact_ids`, of those scheduled contacts only (the
  pass read, `pass_issues_for/2`: a keyed read, not the mission's open set).
  """
  @spec items(binary(), binary(), [binary()] | :all) :: [map()]
  def items(org, mission, contact_ids \\ :all)
  def items(_org, _mission, []), do: []

  def items(org, mission, contact_ids) do
    now = DateTime.utc_now()
    contacts = open_contacts(org, mission, contact_ids)
    holders = holders(org, mission, contacts)
    reservations = Passes.reservations(org, mission, contacts ++ Map.values(holders))

    contacts
    |> Enum.map(fn contact ->
      holder = Map.get(holders, contact.realized_contact_id)

      item(
        contact,
        Map.get(reservations, contact.scheduled_contact_id),
        holder,
        reservations,
        now
      )
    end)
    |> Kernel.++(Unrealized.items(org, mission, now, contact_ids))
    |> Enum.sort_by(&(&1.raised_at || @epoch), DateTime)
  end

  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: 0}
  @impl true
  def counts(org, mission) do
    realized =
      org |> open_query(mission) |> select([row], count(row.realized_contact_id)) |> Repo.one()

    %{open: realized + Unrealized.count(org, mission), acknowledged: 0}
  end

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  @impl true
  def resolved_since(org, mission, %DateTime{} = since) do
    for contact <- with_failure(org, mission),
        failure = contact.metadata["start_failure"],
        {action, at, by} <- resolution(failure),
        at != nil and DateTime.compare(at, since) != :lt do
      %{
        id: contact.realized_contact_id,
        source: @source,
        # fe-ops: null on a realization item, so 'Set up at' reads apart from 'Started at'.
        realized_contact_id: contact.realized_contact_id,
        resolved_by: by,
        action: action,
        resolved_at: at
      }
    end ++ Unrealized.resolved_since(org, mission, since)
  end

  @doc """
  The resolved item of a missed pass an operator marked as seen (control wrote it, from
  `AttentionActions.acknowledge_missed_start/3`). Realized or, with no run, scheduled.
  """
  @spec resolved_item(
          RealizedContact.t() | ScheduledContact.t(),
          binary(),
          binary(),
          map(),
          DateTime.t()
        ) ::
          map()
  def resolved_item(%ScheduledContact{} = contact, org, mission, actor, now),
    do: Unrealized.resolved_item(contact, org, mission, actor, now)

  def resolved_item(%RealizedContact{} = contact, org, mission, actor, now) do
    reservations = Passes.reservations(org, mission, [contact])

    contact
    |> item(Map.get(reservations, contact.scheduled_contact_id), nil, reservations, now)
    |> Map.merge(%{
      state: "resolved",
      acknowledged_by: actor,
      resolution: %{action: "acknowledged", actor: actor, at: now, note: nil}
    })
  end

  defp resolution(%{"started_at" => at}),
    do: [{"started", Passes.timestamp(at), %{"kind" => "system"}}]

  defp resolution(%{"acknowledged_at" => at, "acknowledged_by" => by}),
    do: [{"acknowledged", Passes.timestamp(at), by}]

  defp resolution(_failure), do: []

  defp open_contacts(org, mission, contact_ids) do
    org
    |> open_query(mission)
    |> keyed(contact_ids)
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  defp keyed(query, :all), do: query
  defp keyed(query, ids), do: where(query, [row], row.scheduled_contact_id in ^ids)

  # A failure not yet started or acknowledged: the predicate of `realized_contacts_start_open_idx`
  # (QA-2212), so the read is the open failures, never the mission's contacts.
  defp open_query(org, mission) do
    from(row in RealizedContactRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          fragment(
            "jsonb_typeof(? -> 'value' -> 'start_failure') = 'object' AND NOT jsonb_exists(? -> 'value' -> 'start_failure', 'started_at') AND NOT jsonb_exists(? -> 'value' -> 'start_failure', 'realized_at') AND NOT jsonb_exists(? -> 'value' -> 'start_failure', 'acknowledged_at')",
            row.metadata,
            row.metadata,
            row.metadata,
            row.metadata
          )
    )
  end

  # Every contact that ever failed to start (`realized_contacts_start_failure_idx`): the failures,
  # not the mission's contacts.
  defp with_failure(org, mission) do
    from(row in RealizedContactRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          fragment("(? -> 'value' -> 'start_failure') IS NOT NULL", row.metadata)
    )
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  # For listener_in_use, the pass on the same provider binding that held the listener: the
  # running one, else the latest that realized before this one.
  defp holders(org, mission, contacts) do
    binding_ids =
      for contact <- contacts,
          %{"reason" => "listener_in_use", "provider_binding_id" => id} <- [
            contact.metadata["start_failure"]
          ],
          is_binary(id),
          into: MapSet.new(),
          do: id

    if MapSet.size(binding_ids) == 0 do
      %{}
    else
      candidates = binding_users(org, mission, MapSet.to_list(binding_ids))

      for contact <- contacts,
          %{"provider_binding_id" => id} <- [contact.metadata["start_failure"]],
          holder = holder(contact, id, candidates),
          into: %{},
          do: {contact.realized_contact_id, holder}
    end
  end

  # The contacts that use one of the bindings (`realized_contacts_path_documents_idx`): the
  # holders' candidates, not every contact of the mission (QA-4001).
  defp binding_users(org, mission, binding_ids) do
    documents =
      for id <- binding_ids,
          do:
            Jason.encode!(%{
              "items" => [%{"provider_bindings" => [%{"provider_binding_id" => id}]}]
            })

    from(row in RealizedContactRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          row.lifecycle_state in ["active", "stopped", "completed"] and
          fragment("? @> ANY(?::text[]::jsonb[])", row.path_documents, ^documents)
    )
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end

  defp holder(contact, binding_id, candidates) do
    candidates
    |> Enum.filter(
      &(&1.realized_contact_id != contact.realized_contact_id and uses_binding?(&1, binding_id) and
          realized_before?(&1, contact))
    )
    |> Enum.max_by(&realized_key/1, fn -> nil end)
  end

  defp uses_binding?(%RealizedContact{paths: paths}, binding_id) do
    Enum.any?(paths || [], fn path ->
      Enum.any?(path_bindings(path), &(binding_value(&1) == binding_id))
    end)
  end

  defp path_bindings(%{provider_bindings: bindings}) when is_list(bindings), do: bindings
  defp path_bindings(%{"provider_bindings" => bindings}) when is_list(bindings), do: bindings
  defp path_bindings(_path), do: []

  defp binding_value(%{provider_binding_id: id}), do: id
  defp binding_value(%{"provider_binding_id" => id}), do: id
  defp binding_value(_binding), do: nil

  defp realized_before?(%RealizedContact{realized_at: a}, %RealizedContact{realized_at: b})
       when is_struct(a, DateTime) and is_struct(b, DateTime),
       do: DateTime.compare(a, b) != :gt

  defp realized_before?(_candidate, _contact), do: true

  defp realized_key(%RealizedContact{realized_at: %DateTime{} = at}),
    do: DateTime.to_unix(at, :microsecond)

  defp realized_key(_contact), do: 0

  defp item(%RealizedContact{} = contact, reservation, holder, reservations, now) do
    failure = contact.metadata["start_failure"] || %{}

    %{
      id: contact.realized_contact_id,
      source: @source,
      conflict: conflict(contact, reservation, now),
      state: "open",
      reason: failure["reason"],
      failure_message: failure["failure_message"],
      contact_id: contact.scheduled_contact_id,
      realized_contact_id: contact.realized_contact_id,
      provider_profile_id: contact.metadata["provider_profile_id"],
      provider_profile_name: profile_name(contact),
      # listen_endpoint_claimed (ux U81): the port another mission listens on, and whose it is.
      listen_port: failure["listen_port"],
      transport_id: failure["transport_id"],
      transport_name: failure["transport_name"],
      reason_detail: failure["reason_detail"],
      holder: holder_fields(holder, reservations),
      raised_at: Passes.timestamp(failure["first_failed_at"]),
      last_attempt_at: Passes.timestamp(failure["last_attempt_at"]),
      attempts: failure["attempts"] || 0,
      retry: "automatic",
      expires_at: nil,
      acknowledged_by: nil,
      resolution: nil
    }
    |> Map.merge(Passes.pass(reservation))
  end

  # The window comes from the booking, else the scheduled contact's own ends_at.
  defp conflict(contact, reservation, now),
    do: Settlement.contact_start_window_state(contact, reservation, now)

  defp profile_name(%RealizedContact{organization_id: org, mission_id: mission} = contact) do
    with id when is_binary(id) <- contact.metadata["provider_profile_id"],
         {:ok, profile} <- ManagementContacts.fetch_provider_profile(org, mission, id) do
      (profile.metadata || %{})["display_name"]
    else
      _missing -> nil
    end
  end

  defp holder_fields(nil, _reservations), do: nil

  defp holder_fields(%RealizedContact{} = holder, reservations) do
    reservation = Map.get(reservations, holder.scheduled_contact_id)

    Map.merge(
      %{realized_contact_id: holder.realized_contact_id, contact_id: holder.scheduled_contact_id},
      reservation
      |> Passes.pass()
      |> Map.take([
        :spacecraft_id,
        :provider_reservation_id,
        :ground_station_ref,
        :starts_at,
        :ends_at
      ])
    )
  end
end
