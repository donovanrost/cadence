defmodule Cadence.MissionRuntime.Engine.ContactApi do
  @moduledoc """
  The bodies of the contact functions `Cadence.MissionRuntime.Engine` exposes: what a running realized
  contact has not stored yet, and which listeners refused a second connection.
  """

  alias Cadence.MissionRuntime.Engine.{
    Cluster,
    ContactBacklog,
    OwnListenerRefusals,
    ProfileAcceptor
  }

  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket

  @doc "What the running contact hasn't stored yet: `%{journals, persistence_errors}` (#71)."
  @spec backlog(binary(), binary()) :: map()
  def backlog(mission_id, realized_contact_id),
    do: ContactBacklog.read(ProcessNamespace.default(), mission_id, realized_contact_id)

  @doc "What the contact's journal consumers gave up at the end (`ContactBacklog.incomplete_at_end/3`)."
  @spec incomplete_at_end(binary(), binary()) :: [map()]
  def incomplete_at_end(mission_id, realized_contact_id),
    do:
      ContactBacklog.incomplete_at_end(
        ProcessNamespace.default(),
        mission_id,
        realized_contact_id
      )

  @doc "The contact's frame-SCID cross-check tallies (`ContactBacklog.scid_checks/3`, #102)."
  @spec scid_checks(binary(), binary()) :: [map()]
  def scid_checks(mission_id, realized_contact_id),
    do: ContactBacklog.scid_checks(ProcessNamespace.default(), mission_id, realized_contact_id)

  @doc """
  The mission's shared-listener adapters and Own listeners that refused a second connection,
  cluster-wide: `[%{realized_contact_id, path_id, provider_binding_id,
  connected?, refusals, second_connections_refused, shared_with, listener_endpoint,
  refusals_per_minute}]`. `refusals` is the adapter's
  refusal window (nil until a refusal opens one); `shared_with` the other contacts registered on
  the same listener. Starts nothing; an adapter or acceptor that has gone is left out.
  """
  @spec listener_refusals(binary()) :: [map()]
  def listener_refusals(mission_id) do
    namespace = ProcessNamespace.default()

    shared =
      namespace
      |> Cluster.select([{{{:profile_acceptor, mission_id, :_}, :"$1", :_}, [], [:"$1"]}])
      |> Enum.flat_map(&acceptor_refusals(ProfileAcceptor.snapshot(&1)))

    own =
      for adapter <- OwnListenerRefusals.adapters(namespace, mission_id),
          {:ok, state} <- [adapter_refusals(adapter)],
          do: Map.put(state, :shared_with, [])

    shared ++ own
  end

  @doc "`listener_refusals/1` for one contact (its settler reads it at LOS)."
  @spec listener_refusals(binary(), binary()) :: [map()]
  def listener_refusals(mission_id, realized_contact_id) do
    mission_id
    |> listener_refusals()
    |> Enum.filter(&(&1.realized_contact_id == realized_contact_id))
  end

  defp acceptor_refusals(nil), do: []

  defp acceptor_refusals(snapshot) do
    registrations = snapshot.registrations
    contacts = registrations |> Enum.map(& &1.realized_contact_id) |> Enum.uniq()

    for registration <- registrations,
        {:ok, state} <- [adapter_refusals(registration.adapter)] do
      Map.merge(state, %{
        realized_contact_id: registration.realized_contact_id,
        path_id: registration.path_id,
        provider_binding_id: registration.provider_binding_id,
        listener_endpoint: snapshot.endpoint,
        refusals_per_minute: snapshot.refusals_per_minute,
        shared_with: List.delete(contacts, registration.realized_contact_id)
      })
    end
  end

  defp adapter_refusals(adapter) do
    TCPSocket.refusals(adapter)
  catch
    :exit, _gone -> :error
  end
end
