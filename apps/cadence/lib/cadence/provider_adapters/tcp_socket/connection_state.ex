defmodule Cadence.ProviderAdapters.TCPSocket.ConnectionState do
  @moduledoc false

  alias Cadence.Ids
  alias Cadence.OperationalEvents
  alias Cadence.OperationalEvents.Event

  require Logger

  @observable_id "comms.transport.connection_state"

  def new(opts) do
    transport_id =
      Keyword.get(opts, :provider_binding_metadata, %{})["materialized_from_transport_id"]

    org = Keyword.get(opts, :organization_id)

    if Keyword.get(opts, :observe_connection_state?, false) and is_binary(org) and org != "" and
         is_binary(transport_id) and transport_id != "" do
      realized_contact_id = Keyword.fetch!(opts, :realized_contact_id)
      scheduled_contact_id = Keyword.get(opts, :scheduled_contact_id)

      %{
        status: nil,
        quiet_check: nil,
        activity_ms: nil,
        scope: %{
          organization_id: org,
          mission_id: Keyword.fetch!(opts, :mission_id),
          observable_id: @observable_id,
          resource_id: transport_id,
          transport_id: transport_id,
          adapter_key: :tcp_socket,
          contact_id: scheduled_contact_id || realized_contact_id,
          scheduled_contact_id: scheduled_contact_id,
          realized_contact_id: realized_contact_id,
          ground_station_id: Keyword.get(opts, :ground_station_id),
          spacecraft_id: Keyword.get(opts, :source_endpoint_spacecraft_id),
          source_endpoint_id: Keyword.get(opts, :source_endpoint_ref)
        }
      }
    end
  end

  def transition(state, status, reason \\ nil)

  def transition(%{connection_observation: nil} = state, _status, _reason), do: state
  def transition(%{connection_observation: %{status: status}} = state, status, _reason), do: state

  def transition(%{connection_observation: observation} = state, status, reason) do
    attrs =
      Map.merge(observation.scope, %{
        snapshot_id: Ids.new("connection_snapshot"),
        connection_state: status,
        observed_at: DateTime.utc_now(),
        metadata: if(reason, do: %{"reason" => reason}, else: %{})
      })

    persist(attrs)
    put_in(state.connection_observation.status, status)
  end

  def connected(state) do
    state
    |> transition(:connected)
    |> note_activity()
  end

  def disconnected(state, reason) do
    state
    |> cancel_quiet_check()
    |> transition(:disconnected, reason)
  end

  def refused(%{socket: nil} = state), do: transition(state, :degraded, "peer_refused")
  def refused(state), do: state

  def activity(%{socket: socket} = state, %{bytes_received: n})
      when not is_nil(socket) and n > 0,
      do: connected(state)

  def activity(state, _batch), do: state

  def reads_paused(state, true), do: cancel_quiet_check(state)
  def reads_paused(state, false), do: note_activity(state)

  def quiet_check(%{connection_observation: %{quiet_check: ref} = observation} = state, ref)
      when is_reference(ref) do
    state = put_in(state.connection_observation.quiet_check, nil)
    elapsed_ms = System.monotonic_time(:millisecond) - observation.activity_ms
    remaining = state.quiet_connection_ms - elapsed_ms

    if remaining <= 0,
      do: transition(state, :degraded, "quiet"),
      else: schedule_quiet_check(state, remaining)
  end

  def quiet_check(state, _ref), do: state

  defp note_activity(%{direction: :downlink, connection_observation: %{} = observation} = state) do
    state = put_in(state.connection_observation.activity_ms, System.monotonic_time(:millisecond))

    if is_nil(observation.quiet_check) and not state.reads_paused? and
         observation.status == :connected,
       do: schedule_quiet_check(state, state.quiet_connection_ms),
       else: state
  end

  defp note_activity(state), do: state

  defp schedule_quiet_check(state, delay) do
    ref = :erlang.start_timer(delay, self(), :tcp_connection_quiet)
    put_in(state.connection_observation.quiet_check, ref)
  end

  defp cancel_quiet_check(%{connection_observation: %{quiet_check: ref}} = state)
       when is_reference(ref) do
    Process.cancel_timer(ref)
    put_in(state.connection_observation.quiet_check, nil)
  end

  defp cancel_quiet_check(state), do: state

  defp persist(attrs) do
    case attrs
         |> Event.from_operational_observable_state_snapshot()
         |> OperationalEvents.persist_event() do
      {:ok, _event} -> :ok
      {:error, reason} -> log_failure(attrs, reason)
    end
  rescue
    reason in [DBConnection.ConnectionError, DBConnection.OwnershipError, Postgrex.Error] ->
      log_failure(attrs, reason.__struct__)
  end

  defp log_failure(attrs, reason) do
    Logger.warning(
      "TCP connection observation for #{attrs.transport_id} failed: #{inspect(reason)}"
    )
  end
end
