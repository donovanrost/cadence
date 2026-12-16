defmodule Cadence.Control.Settlement.AttentionActions do
  @moduledoc """
  The operator actions behind the contact attention sources (ux U37, U45, U81): marking a missed
  pass, a lost settlement or a SCID mismatch as seen, and starting a stopped settlement replay
  again. Each writes the contact's lifecycle metadata, so each is control's (ADR-025: Reads
  writes no plane state); the Reads sources (`Cadence.Reads.ContactStartAttention`,
  `ContactSettlementAttention`, `ScidMismatchAttention`) keep their items and call these.

  Every action authorizes the operator (`:operate_mission`), checks the contact is in the state
  the action applies to (anything else is `{:error, :attention_item_not_found}`), writes, and
  publishes `:attention_changed`. It returns the updated contact, who acted and when, and the
  Reads source builds the resolved item from them.
  """

  @behaviour Cadence.Platform.Attention.Contracts.Actor

  import Ecto.Query

  alias Cadence.Control.Bookings.BookingResolutions
  alias Cadence.Control.Schedule.ContactStore
  alias Cadence.Control.Settlement.ContactSettlement

  alias Cadence.Control.Schedule.Contracts.{
    ContactStartFailure,
    RealizedContact,
    ScheduledContact
  }

  alias Cadence.Control.Bookings.Store.ProviderReservationRow
  alias Cadence.Control.Settlement.ScidMismatch
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates

  @contact_sources ~w(pass_resolution contact_settlement contact_start contact_scid_mismatch)

  @impl true
  def sources, do: @contact_sources

  @doc """
  The `Cadence.Platform.Attention.Contracts.Actor` entry: routes an operator action on a contact
  attention source to the write below. A missed pass is marked as seen by operators only
  (`{:forbidden, :missed_pass}`).
  """
  @impl true
  def act(:acknowledge, "pass_resolution", scope, mission, key, _input, _before),
    do: BookingResolutions.acknowledge_conflict(scope, mission, key)

  def act(:resolve, "pass_resolution", scope, mission, key, %{reason: text}, _before),
    do: BookingResolutions.resolve_conflict(scope, mission, key, text)

  def act(:acknowledge, "contact_settlement", scope, mission, key, _input, _before),
    do: acknowledge_lost_settlement(scope, mission, key)

  def act(:retry, "contact_settlement", scope, mission, key, _input, _before),
    do: retry_settlement(scope, mission, key)

  def act(:acknowledge, "contact_start", scope, mission, key, _input, _before) do
    case acknowledge_missed_start(scope, mission, key) do
      {:error, :forbidden} -> {:error, {:forbidden, :missed_pass}}
      other -> other
    end
  end

  def act(:acknowledge, "contact_scid_mismatch", scope, mission, key, _input, _before),
    do: acknowledge_scid_mismatch(scope, mission, key)

  def act(_action, _source, _scope, _mission, _key, _input, _before),
    do: {:error, :attention_item_not_found}

  @type acknowledged(contact) :: {:ok, %{contact: contact, actor: map(), at: DateTime.t()}}

  @doc """
  Marks a missed pass as seen. `id` is a realized contact's, else (no run exists) a scheduled
  contact's that couldn't be realized. A pass still in its window is
  `{:error, :contact_start_not_missed}`.
  """
  @spec acknowledge_missed_start(Scope.t(), binary(), binary()) ::
          acknowledged(RealizedContact.t() | ScheduledContact.t()) | {:error, term()}
  def acknowledge_missed_start(%Scope{} = scope, mission, id) do
    now = DateTime.utc_now()
    org = scope.organization_id

    with {:ok, actor} <- actor(scope, mission),
         {:ok, contact} <- acknowledge_start(org, mission, id, actor, now) do
      ScopedReadUpdates.publish(:attention_changed, org, mission)
      {:ok, %{contact: contact, actor: actor, at: now}}
    end
  end

  defp acknowledge_start(org, mission, id, actor, now) do
    case fetch_open_start(ContactStore.fetch_realized(org, mission, id)) do
      {:ok, contact} ->
        acknowledge_start_failure(
          contact,
          org,
          mission,
          actor,
          now,
          &ContactStore.update_realized_lifecycle/3
        )

      # No realized contact by that id: an unrealized pass's item (RealizationFailure).
      {:error, :attention_item_not_found} ->
        with {:ok, contact} <- fetch_open_start(ContactStore.fetch_scheduled(org, mission, id)) do
          acknowledge_start_failure(
            contact,
            org,
            mission,
            actor,
            now,
            &ContactStore.update_scheduled_lifecycle/3
          )
        end
    end
  end

  defp fetch_open_start({:ok, contact}) when is_struct(contact) do
    case ContactStartFailure.open_failure(contact) do
      %{} = failure ->
        if Map.has_key?(failure, "acknowledged_at"),
          do: {:error, :attention_item_not_found},
          else: {:ok, contact}

      nil ->
        {:error, :attention_item_not_found}
    end
  end

  defp fetch_open_start(_other), do: {:error, :attention_item_not_found}

  defp acknowledge_start_failure(contact, org, mission, actor, now, update) do
    reservation = reservation(org, mission, contact)

    with "missed" <- start_window_state(contact, reservation, now),
         failure =
           Map.merge(contact.metadata["start_failure"], %{
             "acknowledged_at" => DateTime.to_iso8601(now),
             "acknowledged_by" => actor
           }),
         {:ok, updated} <-
           update.(contact, contact.lifecycle_state, %{"start_failure" => failure}) do
      {:ok, updated}
    else
      "not_started" -> {:error, :contact_start_not_missed}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Whether a contact that failed to start is `"missed"` (its window ended without a start) or still
  `"not_started"` (the scheduler retries). The window comes from the booking, else the scheduled
  contact's own `ends_at`.
  """
  @spec start_window_state(RealizedContact.t() | ScheduledContact.t(), map() | nil, DateTime.t()) ::
          String.t()
  def start_window_state(contact, reservation, %DateTime{} = now) do
    ends_at = (reservation && reservation.ends_at) || scheduled_ends_at(contact)
    if ends_at && DateTime.compare(ends_at, now) != :gt, do: "missed", else: "not_started"
  end

  defp scheduled_ends_at(%ScheduledContact{ends_at: ends_at}), do: ends_at

  defp scheduled_ends_at(%RealizedContact{} = contact) do
    case ContactStore.fetch_scheduled(contact.mission_id, contact.scheduled_contact_id) do
      {:ok, scheduled} -> scheduled.ends_at
      _other -> nil
    end
  end

  defp reservation(org, mission, contact) do
    case contact.scheduled_contact_id do
      id when is_binary(id) ->
        from(row in ProviderReservationRow,
          where:
            row.organization_id == ^org and row.mission_id == ^mission and
              row.scheduled_contact_id == ^id,
          limit: 1
        )
        |> Repo.one()
        |> case do
          nil -> nil
          row -> ProviderReservationRow.to_domain(row)
        end

      _none ->
        nil
    end
  end

  @doc """
  Closes a lost settlement (journal off: the backlog is gone) as seen by the operator. A
  recoverable one is `{:error, :attention_item_not_found}`.
  """
  @spec acknowledge_lost_settlement(Scope.t(), binary(), binary()) ::
          acknowledged(RealizedContact.t()) | {:error, term()}
  def acknowledge_lost_settlement(%Scope{} = scope, mission, id) do
    with {:ok, actor} <- actor(scope, mission),
         {:ok, contact} <- fetch_lost(scope.organization_id, mission, id),
         at = DateTime.utc_now(),
         settlement =
           Map.merge(contact.metadata["settlement"], %{
             "acknowledged_at" => DateTime.to_iso8601(at),
             "acknowledged_by" => actor
           }),
         {:ok, updated} <-
           ContactStore.update_realized_lifecycle(contact, contact.lifecycle_state, %{
             "settlement" => settlement
           }) do
      ScopedReadUpdates.publish(:attention_changed, scope.organization_id, mission)
      {:ok, %{contact: updated, actor: actor, at: at}}
    end
  end

  @doc """
  Starts replay again for a contact whose replay stopped after 6 failed attempts. While Cadence
  is still retrying it is `{:error, {:retry_not_manual, contact}}` (a double click or a stale
  screen gets the contact back).
  """
  @spec retry_settlement(Scope.t(), binary(), binary()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def retry_settlement(%Scope{} = scope, mission, id) do
    with {:ok, _actor} <- actor(scope, mission),
         {:ok, contact} <- fetch_unsettled(scope.organization_id, mission, id) do
      case ContactSettlement.retry(contact) do
        {:ok, updated} ->
          ScopedReadUpdates.publish(:attention_changed, scope.organization_id, mission)
          {:ok, updated}

        {:error, :retry_not_manual} ->
          {:error, {:retry_not_manual, contact}}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  defp fetch_unsettled(org, mission, id) do
    case ContactStore.fetch_realized(org, mission, id) do
      {:ok,
       %RealizedContact{metadata: %{"settlement" => %{"state" => "unsettled"} = s}} = contact}
      when not is_map_key(s, "acknowledged_at") ->
        {:ok, contact}

      _other ->
        {:error, :attention_item_not_found}
    end
  end

  defp fetch_lost(org, mission, id) do
    case ContactStore.fetch_realized(org, mission, id) do
      {:ok,
       %RealizedContact{
         metadata: %{
           "settlement" => %{"state" => "unsettled", "backlog" => %{"lost" => true}} = s
         }
       } = contact}
      when not is_map_key(s, "acknowledged_at") ->
        {:ok, contact}

      _other ->
        {:error, :attention_item_not_found}
    end
  end

  @doc """
  Marks the pass as seen: resolves the SCID mismatch item at once. The acknowledgement is kept
  outside the settlement (`ScidMismatch.acknowledgement_key/0`) so a re-settle can't wipe it. Not
  open (seen, retired, or never raised): `{:error, :attention_item_not_found}`.
  """
  @spec acknowledge_scid_mismatch(Scope.t(), binary(), binary()) ::
          acknowledged(RealizedContact.t()) | {:error, term()}
  def acknowledge_scid_mismatch(%Scope{} = scope, mission, id) do
    now = DateTime.utc_now()

    with {:ok, actor} <- actor(scope, mission),
         {:ok, contact} <- fetch_open_mismatch(scope.organization_id, mission, id, now),
         {:ok, updated} <-
           ContactStore.update_realized_lifecycle(contact, contact.lifecycle_state, %{
             ScidMismatch.acknowledgement_key() => %{
               "acknowledged_at" => DateTime.to_iso8601(now),
               "acknowledged_by" => actor
             }
           }) do
      ScopedReadUpdates.publish(:attention_changed, scope.organization_id, mission)
      {:ok, %{contact: updated, actor: actor, at: now}}
    end
  end

  defp fetch_open_mismatch(org, mission, id, now) do
    with {:ok, %RealizedContact{} = contact} <- ContactStore.fetch_realized(org, mission, id),
         true <- ScidMismatch.raised?(contact) and ScidMismatch.lifecycle(contact, now).open? do
      {:ok, contact}
    else
      _not_open -> {:error, :attention_item_not_found}
    end
  end

  # todo(authz): Cedar should decide who may act on these items (any operator today).
  defp actor(%Scope{user: %{user_id: id, display_name: name}} = scope, mission) do
    with :ok <-
           Policy.authorize(scope, :operate_mission, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }),
         do: {:ok, %{"kind" => "user", "id" => id, "name" => name}}
  end

  defp actor(%Scope{}, _mission), do: {:error, :forbidden}
end
