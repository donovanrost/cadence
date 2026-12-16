defmodule Cadence.Contacts.Bookings.ProviderReservationReconciler do
  @moduledoc """
  Safety poller that converges durable provider reservations.

  The process stores only polling cadence. Reservation truth, idempotency, and
  lifecycle evidence remain in Postgres and are re-read after every restart.
  """

  use GenServer

  require Logger

  alias Cadence.Boundary.Modules
  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation

  alias Cadence.Contacts.Bookings.{
    ProviderReservationChanges,
    ProviderReservations,
    ReservationContactRepair
  }

  alias Cadence.GroundNetwork.ProviderClients
  alias Cadence.GroundNetwork.Providers

  alias Cadence.GroundNetwork.{ProviderContact, ProviderCredentialResolver}
  alias Cadence.GroundNetwork.Providers.Contracts.ProviderError
  alias Cadence.GroundNetwork.ProviderSetup
  alias Cadence.GroundNetwork.ProviderSetup.Contracts.MissionProvider

  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Organizations

  @default_poll_interval_ms 5_000
  @default_backoff_ms 5_000
  @default_max_concurrency 4

  def start_link(opts) when is_list(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @spec reconcile_now(GenServer.server()) :: {:ok, map()}
  def reconcile_now(server \\ __MODULE__), do: GenServer.call(server, :reconcile_now, :infinity)

  @spec reconcile_due(binary(), keyword()) :: {:ok, map()}
  def reconcile_due(organization_id, opts)
      when is_binary(organization_id) and is_list(opts) do
    now = Keyword.get(opts, :now, DateTime.utc_now())
    backoff_ms = Keyword.get(opts, :backoff_ms, @default_backoff_ms)
    due_before = DateTime.add(now, -backoff_ms, :millisecond)
    mission_id = Keyword.get(opts, :mission_id)

    case ProviderReservationChanges.expire_ended(organization_id,
           mission_id: mission_id,
           now: now
         ) do
      {:ok, _count} -> :ok
      {:error, reason} -> Logger.warning("Could not expire provider changes: #{inspect(reason)}")
    end

    reservations =
      ProviderReservations.list_due_for_reconciliation(
        organization_id,
        mission_id: mission_id,
        due_before: due_before,
        now: now,
        limit: Keyword.get(opts, :limit, 100)
      )

    results =
      reservations
      |> Task.async_stream(
        &reconcile_one(&1, Keyword.put(opts, :poll_now, now)),
        max_concurrency: Keyword.get(opts, :max_concurrency, @default_max_concurrency),
        ordered: false,
        timeout: :infinity
      )
      |> Enum.map(fn
        {:ok, result} -> result
        {:exit, reason} -> {:error, {:reconciliation_task_exit, reason}}
      end)

    # The re-check (api-ops): a lost reservation whose contact release failed after its
    # transition committed isn't polled again, so each cycle releases any still open.
    :ok =
      ReservationContactRepair.sweep(organization_id,
        mission_id: mission_id,
        now: now
      )

    {:ok, summarize(results)}
  end

  @spec reconcile_all(keyword()) :: {:ok, map()}
  def reconcile_all(opts \\ []) when is_list(opts) do
    summaries =
      Organizations.list_organizations()
      |> Enum.map(fn organization ->
        {:ok, summary} = reconcile_due(organization.organization_id, opts)
        summary
      end)

    {:ok,
     Enum.reduce(summaries, empty_summary(), fn summary, acc ->
       Map.merge(acc, summary, fn
         :results, left, right -> left ++ right
         _key, left, right -> left + right
       end)
     end)}
  end

  @impl true
  def init(opts) do
    interval = Keyword.get(opts, :safety_poll_interval_ms, @default_poll_interval_ms)
    state = %{interval: interval, reconcile_opts: Keyword.delete(opts, :name)}
    schedule_poll(interval)
    {:ok, state}
  end

  @impl true
  def handle_call(:reconcile_now, _from, state) do
    {:ok, summary} = reconcile_all(state.reconcile_opts)
    {:reply, {:ok, summary}, state}
  end

  @impl true
  def handle_info(:poll, state) do
    {:ok, _summary} = reconcile_all(state.reconcile_opts)
    schedule_poll(state.interval)
    {:noreply, state}
  end

  defp reconcile_one(reservation, opts) do
    reconcile_reservation(reservation, opts)
  end

  @doc "Runs authoritative reconciliation for one already-scoped durable reservation."
  @spec reconcile_reservation(ProviderReservation.t(), keyword()) ::
          {:ok, ProviderReservation.t()}
          | {:error, ProviderReservation.t(), term()}
          | {:error, term()}
  def reconcile_reservation(reservation, opts \\ []) do
    with :ok <-
           ProviderSetup.check_not_archived(
             reservation.organization_id,
             reservation.mission_id,
             reservation.provider_id
           ) do
      reservation
      |> read_and_apply(opts)
      |> schedule_next_poll(Keyword.get_lazy(opts, :poll_now, &DateTime.utc_now/0))
    end
  end

  # The next read by the band of the reservation as this read left it (api-ops: after the answer,
  # so a move into the 30 min window polls at 5 s from this poll; on an error the band too, never
  # due-now, so a provider outage isn't a hot poll). A lost lock race leaves it to the other
  # writer, which made it due now.
  defp schedule_next_poll({:error, _reservation, :provider_reservation_changed} = result, _now),
    do: result

  defp schedule_next_poll(result, now) do
    case result do
      {:ok, %ProviderReservation{} = updated} ->
        ProviderReservations.schedule_next_poll(updated, now)

      {:error, %ProviderReservation{} = read, _reason} ->
        ProviderReservations.schedule_next_poll(read, now)

      _no_reservation ->
        :ok
    end

    result
  end

  defp read_and_apply(reservation, opts) do
    with {:ok, provider} <-
           ProviderSetup.fetch_provider_version(
             reservation.organization_id,
             reservation.mission_id,
             reservation.provider_id,
             reservation.provider_version
           ),
         {:ok, context, call_opts} <- provider_context(provider, opts),
         {:ok, client} <- resolve_client(context, opts),
         {:ok, response} <- fetch_provider_state(client, context, reservation, call_opts),
         {:ok, response} <- reservation_result(response),
         {:ok, updated} <-
           apply_status(opts).(
             reservation.organization_id,
             reservation.mission_id,
             reservation.provider_reservation_id,
             response
           ) do
      {:ok, updated}
    else
      # Tagged so a caller decides from THIS read, not from the row's stored state (api-ops
      # 11-14): an earlier configuration failure stays on the row through a later transient error.
      {:error, {:provider_configuration_failure, failed_reservation, reason}} ->
        {:error, failed_reservation, {:provider_configuration_failure, reason}}

      # The row changed between read and write (another writer won the lock): not a failure of
      # the booking. Retried next cycle, nothing recorded (director 11-14: 007's reservation was
      # failed by exactly this).
      {:error, :provider_reservation_changed} ->
        {:error, reservation, :provider_reservation_changed}

      {:error, :mission_provider_archived} = error ->
        error

      {:error, reason} ->
        record_reconciliation_error(reservation, reason)
    end
  end

  # Tests replace it to reproduce a lost lock race (007, director 11-14), which needs a second
  # writer at an exact instant.
  defp apply_status(opts),
    do: Keyword.get(opts, :apply_provider_status, &ProviderReservations.apply_provider_status/4)

  defp fetch_provider_state(client, context, reservation, opts) do
    call_opts = provider_call_opts(opts)

    case reservation.response_document["id"] || reservation.provider_contact_ref do
      provider_contact_ref when is_binary(provider_contact_ref) and provider_contact_ref != "" ->
        client.describe_contact(context, provider_contact_ref, call_opts)

      _other ->
        if Modules.exports?(client, :find_contact_by_client_reference, 3) do
          client.find_contact_by_client_reference(
            context,
            reservation.idempotency_key,
            call_opts
          )
        else
          {:error, :provider_client_reference_recovery_unsupported}
        end
    end
  end

  defp record_reconciliation_error(reservation, reason) do
    error_document = %{
      "lifecycle_state" => Atom.to_string(reservation.lifecycle_state),
      "reason" => encode_error(reason),
      "recorded_at" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "source" => "provider_reservation_reconciler"
    }

    case ProviderReservations.record_provider_error(
           reservation.organization_id,
           reservation.mission_id,
           reservation.provider_reservation_id,
           error_document
         ) do
      {:ok, updated} -> {:error, updated, reason}
      {:error, persistence_reason} -> {:error, reservation, {reason, persistence_reason}}
    end
  end

  defp resolve_client(context, opts) do
    case Keyword.fetch(opts, :client) do
      {:ok, client} -> {:ok, client}
      :error -> ProviderClients.fetch(context)
    end
  end

  defp provider_context(%MissionProvider{} = provider, opts) do
    with {:ok, context} <-
           Providers.context_from_provider(provider, require_active_grant?: false) do
      {:ok, context,
       Keyword.put_new(opts, :credential_resolver, ProviderCredentialResolver.resolver(opts))}
    end
  end

  defp reservation_result(%ProviderContact{} = contact),
    do: {:ok, ProviderContact.to_reservation_result(contact)}

  defp reservation_result(response) when is_map(response), do: {:ok, response}
  defp reservation_result(_response), do: {:error, {:malformed_provider_response, :contact}}

  defp encode_error(%ProviderError{} = error), do: ProviderError.to_map(error)
  defp encode_error(reason), do: JsonDocument.encode(reason)

  defp provider_call_opts(opts) do
    Keyword.drop(opts, [
      :backoff_ms,
      :client,
      :limit,
      :max_concurrency,
      :mission_id,
      :now,
      :safety_poll_interval_ms
    ])
  end

  defp summarize(results) do
    Enum.reduce(results, %{empty_summary() | results: results}, fn
      {:ok, _reservation}, acc ->
        %{acc | processed: acc.processed + 1, converged: acc.converged + 1}

      {:error, _reservation, _reason}, acc ->
        %{acc | processed: acc.processed + 1, errors: acc.errors + 1}

      {:error, _reason}, acc ->
        %{acc | processed: acc.processed + 1, errors: acc.errors + 1}
    end)
  end

  defp empty_summary, do: %{processed: 0, converged: 0, errors: 0, results: []}

  defp schedule_poll(interval), do: Process.send_after(self(), :poll, interval)
end
