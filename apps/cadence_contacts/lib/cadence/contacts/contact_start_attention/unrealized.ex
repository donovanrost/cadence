defmodule Cadence.Contacts.ContactStartAttention.Unrealized do
  @moduledoc """
  `contact_start` items for scheduled passes that couldn't be realized (`RealizationFailure`; U45,
  lead 11-17 option A): no run exists, so the item is anchored on the booking. `id` is the
  scheduled contact id (a realized item's is its realized contact, `<scheduled>_run`, so they
  never collide) and `realized_contact_id` is null. Otherwise as a realized item: `not_started`
  while the window is open (the scheduler retries every reconcile), `missed` after, marked as seen
  by an operator; resolved `started` once realization succeeds.
  """

  import Ecto.Query

  alias Cadence.Contacts.ContactStartAttention.Passes
  alias Cadence.Contacts.Schedule.ContactStore.ScheduledContactRow
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact
  alias Cadence.Contacts.Settlement
  alias Cadence.Platform.Repo

  @source "contact_start"

  @spec items(binary(), binary(), DateTime.t(), [binary()] | :all) :: [map()]
  def items(org, mission, %DateTime{} = now, contact_ids \\ :all) do
    contacts = open(org, mission, contact_ids)
    reservations = Passes.reservations(org, mission, contacts)
    Enum.map(contacts, &item(&1, Map.get(reservations, &1.scheduled_contact_id), now))
  end

  @spec count(binary(), binary()) :: non_neg_integer()
  def count(org, mission),
    do: org |> open_query(mission) |> select([row], count(row.scheduled_contact_id)) |> Repo.one()

  @spec resolved_since(binary(), binary(), DateTime.t()) :: [map()]
  def resolved_since(org, mission, %DateTime{} = since) do
    for contact <- with_failure(org, mission),
        failure = contact.metadata["start_failure"],
        {action, at, by} <- resolution(failure),
        at != nil and DateTime.compare(at, since) != :lt do
      %{
        id: contact.scheduled_contact_id,
        source: @source,
        # The item's, as it was while open: null even once realized (fe-ops' 'Set up at').
        realized_contact_id: nil,
        resolved_by: by,
        action: action,
        resolved_at: at
      }
    end
  end

  @doc "The resolved item of an unrealized pass an operator marked as seen (control wrote it)."
  @spec resolved_item(ScheduledContact.t(), binary(), binary(), map(), DateTime.t()) :: map()
  def resolved_item(%ScheduledContact{} = contact, org, mission, actor, %DateTime{} = now) do
    reservation =
      Map.get(Passes.reservations(org, mission, [contact]), contact.scheduled_contact_id)

    contact
    |> item(reservation, now)
    |> Map.merge(%{
      state: "resolved",
      acknowledged_by: actor,
      resolution: %{action: "acknowledged", actor: actor, at: now, note: nil}
    })
  end

  defp open(org, mission, contact_ids) do
    org
    |> open_query(mission)
    |> keyed(contact_ids)
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  defp keyed(query, :all), do: query
  defp keyed(query, ids), do: where(query, [row], row.scheduled_contact_id in ^ids)

  # The predicate of `scheduled_contacts_start_open_idx` (QA-2212): the failures neither realized
  # nor acknowledged, never the mission's scheduled contacts.
  defp open_query(org, mission) do
    from(row in ScheduledContactRow,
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

  defp with_failure(org, mission) do
    from(row in ScheduledContactRow,
      where:
        row.organization_id == ^org and row.mission_id == ^mission and
          fragment("(? -> 'value' -> 'start_failure') IS NOT NULL", row.metadata)
    )
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  defp resolution(%{"realized_at" => at}),
    do: [{"started", Passes.timestamp(at), %{"kind" => "system"}}]

  defp resolution(%{"acknowledged_at" => at, "acknowledged_by" => by}),
    do: [{"acknowledged", Passes.timestamp(at), by}]

  defp resolution(_failure), do: []

  defp item(%ScheduledContact{} = contact, reservation, now) do
    failure = contact.metadata["start_failure"] || %{}

    %{
      id: contact.scheduled_contact_id,
      source: @source,
      conflict: conflict(contact, reservation, now),
      state: "open",
      reason: failure["reason"],
      failure_message: failure["failure_message"],
      contact_id: contact.scheduled_contact_id,
      realized_contact_id: nil,
      provider_profile_id: nil,
      provider_profile_name: nil,
      listen_port: failure["listen_port"],
      transport_id: failure["transport_id"],
      transport_name: failure["transport_name"],
      holder: nil,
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
  defp conflict(%ScheduledContact{} = contact, reservation, now),
    do: Settlement.contact_start_window_state(contact, reservation, now)
end
