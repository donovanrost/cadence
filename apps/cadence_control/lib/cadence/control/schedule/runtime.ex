defmodule Cadence.Control.Schedule.Runtime do
  @moduledoc """
  Control's handoff of a realized contact to the runtime: builds the exact runtime spec (paths,
  SCIDs, source endpoints, listener authorizations) and starts, stops and asks about the
  contact's runtime in data.
  """

  alias Cadence.Control.Bookings.Contracts.ProviderReservation
  alias Cadence.Control.Bookings.ProviderReservations
  alias Cadence.Control.Schedule.Contracts.RealizedContact
  alias Cadence.Control.Settlement.ListenerRefusals

  alias Cadence.Control.DeliveryListeners
  alias Cadence.Data.IngressJournal
  alias Cadence.Data.Runtime, as: DataRuntime
  alias Cadence.Data.Runtime.Contracts.RealizedContactRuntimeSpec
  alias Cadence.Management.Comms
  alias Cadence.Management.FleetDirectory
  alias Cadence.Management.GroundStations
  alias Cadence.Management.GroundStations.Contracts.StationRefs

  @spec start_realized_contact(RealizedContact.t()) :: {:ok, pid()} | {:error, term()}
  def start_realized_contact(%RealizedContact{} = realized_contact) do
    # SAFETY: a listen host:port is one mission's (ListenClaims). A pass whose pinned listener
    # another mission also claims doesn't start, so neither mission's listener can take the
    # other's peer (fail closed).
    with :ok <- Comms.check_listen_paths(realized_contact.mission_id, realized_contact.paths),
         {:ok, %RealizedContactRuntimeSpec{} = spec} <- runtime_spec(realized_contact) do
      DataRuntime.start_realized_contact(spec)
    end
  end

  @doc """
  Starts an ended contact's runtime without intake, to store what its ingress journal kept
  (DECISIONS #71 replay): journals, executor and projector only; no provider adapter or transport.
  """
  @spec start_replay(RealizedContact.t()) :: {:ok, pid()} | {:error, term()}
  def start_replay(%RealizedContact{} = realized_contact) do
    with {:ok, %RealizedContactRuntimeSpec{} = spec} <-
           runtime_spec(realized_contact, intake?: false) do
      DataRuntime.start_realized_contact(spec)
    end
  end

  @spec stop_realized_contact(binary(), binary()) :: :ok | {:error, term()}
  def stop_realized_contact(mission_id, realized_contact_id),
    do: DataRuntime.stop_realized_contact(mission_id, realized_contact_id)

  @spec stop_realized_contact_sync(binary(), binary()) :: :ok | {:error, term()}
  def stop_realized_contact_sync(mission_id, realized_contact_id),
    do: DataRuntime.stop_realized_contact_sync(mission_id, realized_contact_id)

  @spec quiesce_realized_contact(binary(), binary()) :: :ok | {:error, term()}
  def quiesce_realized_contact(mission_id, realized_contact_id),
    do: DataRuntime.quiesce_realized_contact(mission_id, realized_contact_id)

  @spec terminate_realized_contact(binary(), binary()) :: :ok | {:error, term()}
  def terminate_realized_contact(mission_id, realized_contact_id),
    do: DataRuntime.terminate_realized_contact(mission_id, realized_contact_id)

  @spec realized_contact_journal_backlog(binary(), binary()) :: map()
  def realized_contact_journal_backlog(mission_id, realized_contact_id),
    do: DataRuntime.contact_backlog(mission_id, realized_contact_id)

  @spec realized_contact_incomplete_at_end(binary(), binary()) :: [map()]
  def realized_contact_incomplete_at_end(mission_id, realized_contact_id),
    do: DataRuntime.contact_incomplete_at_end(mission_id, realized_contact_id)

  @spec realized_contact_scid_checks(binary(), binary()) :: [map()]
  def realized_contact_scid_checks(mission_id, realized_contact_id),
    do: DataRuntime.contact_scid_checks(mission_id, realized_contact_id)

  @spec ingress_journal_enabled?() :: boolean()
  def ingress_journal_enabled?, do: IngressJournal.enabled?()

  @spec journaled_realized_contact_ids(binary()) :: MapSet.t(binary())
  def journaled_realized_contact_ids(mission_id),
    do: IngressJournal.journaled_stream_ids(mission_id)

  @spec stored_ingress_journals(binary()) :: [map()]
  def stored_ingress_journals(mission_id), do: IngressJournal.stored_streams(mission_id)

  @doc "The ingress journal's disk (Runtime.Contacts.journal_volume/1, ux U66)."
  @spec ingress_journal_volume(keyword()) :: {:ok, map()} | :unknown
  def ingress_journal_volume(opts \\ []), do: IngressJournal.volume(opts)

  @doc "The mission's shared-listener adapters and their refusals (Runtime.Contacts, ux U50)."
  @spec listener_refusals(binary()) :: [map()]
  def listener_refusals(mission_id), do: DataRuntime.listener_refusals(mission_id)

  @spec listener_refusals(binary(), binary()) :: [map()]
  def listener_refusals(mission_id, realized_contact_id),
    do: DataRuntime.listener_refusals(mission_id, realized_contact_id)

  @doc """
  Second connections refused for a contact (ux U50 Technical details): live while it runs, else
  what its settler recorded at LOS, else nil.
  """
  @spec second_connections_refused(binary(), binary(), binary()) :: non_neg_integer() | nil
  def second_connections_refused(organization_id, mission_id, realized_contact_id),
    do:
      ListenerRefusals.second_connections_refused(
        organization_id,
        mission_id,
        realized_contact_id
      )

  @spec ingress_journal_open?(binary(), binary()) :: boolean()
  def ingress_journal_open?(mission_id, realized_contact_id),
    do: IngressJournal.open?(mission_id, realized_contact_id)

  @spec stored_ingress_journal_drain(map()) ::
          {:drained, non_neg_integer()} | {:not_drained, term(), non_neg_integer()}
  def stored_ingress_journal_drain(stream), do: IngressJournal.stored_stream_drain(stream)

  @spec reclaim_stored_ingress_journal(map()) :: :ok | {:error, term()}
  def reclaim_stored_ingress_journal(stream), do: IngressJournal.reclaim_stored_stream(stream)

  @spec running_realized_contact_ids(binary()) :: [binary()]
  def running_realized_contact_ids(mission_id),
    do: DataRuntime.running_realized_contact_ids(mission_id)

  @spec realized_contact_running?(binary(), binary()) :: boolean()
  def realized_contact_running?(mission_id, realized_contact_id),
    do: DataRuntime.realized_contact_running?(mission_id, realized_contact_id)

  @spec realized_contact_snapshot(binary(), binary()) :: {:ok, map()} | {:error, term()}
  def realized_contact_snapshot(mission_id, realized_contact_id),
    do: DataRuntime.realized_contact_snapshot(mission_id, realized_contact_id)

  defp runtime_spec(realized_contact, opts \\ []) do
    RealizedContactRuntimeSpec.new(%{
      intake?: Keyword.get(opts, :intake?, true),
      runtime_spec_id: "realized_contact_runtime:#{realized_contact.realized_contact_id}",
      generation: 1,
      realized_contact_id: realized_contact.realized_contact_id,
      organization_id: realized_contact.organization_id,
      mission_id: realized_contact.mission_id,
      scheduled_contact_id: realized_contact.scheduled_contact_id,
      source_endpoint_refs: realized_contact.source_endpoint_refs,
      contact_intents: realized_contact.contact_intents,
      paths: Enum.map(realized_contact.paths, &runtime_path(realized_contact, &1)),
      clock_mode: realized_contact.clock_mode,
      initial_time: realized_contact.initial_time,
      metadata: runtime_metadata(realized_contact, opts),
      listener_authorizations: listener_authorizations(realized_contact, opts)
    })
  end

  # A replay runtime starts no adapter, so it needs no authorization.
  defp listener_authorizations(realized_contact, opts) do
    if Keyword.get(opts, :intake?, true),
      do: DeliveryListeners.authorizations_for_contact(realized_contact),
      else: %{}
  end

  defp runtime_metadata(
         %RealizedContact{
           clock_mode: :live,
           organization_id: org,
           mission_id: mission,
           metadata: metadata
         } = contact,
         opts
       )
       when is_binary(org) do
    with true <- Keyword.get(opts, :intake?, true),
         true <- materialized_tcp_path?(contact.paths),
         ref when is_binary(ref) <- metadata["ground_station_ref"] || booked_station_ref(contact),
         %{id: id} when is_binary(id) <-
           StationRefs.resolve(ref, GroundStations.station_ref_index(org, mission)) do
      Map.put(metadata, "ground_station_id", id)
    else
      _unknown -> metadata
    end
  end

  defp runtime_metadata(realized_contact, _opts), do: realized_contact.metadata

  defp materialized_tcp_path?(paths) do
    Enum.any?(paths, fn path ->
      Enum.any?(path.provider_bindings, fn binding ->
        binding.adapter_key == :tcp_socket and
          is_binary(binding.metadata["materialized_from_transport_id"])
      end)
    end)
  end

  defp booked_station_ref(%RealizedContact{
         organization_id: org,
         mission_id: mission,
         scheduled_contact_id: scheduled_id,
         metadata: %{"provider_reservation_id" => reservation_id}
       })
       when is_binary(scheduled_id) and is_binary(reservation_id) do
    case ProviderReservations.fetch(org, mission, reservation_id) do
      {:ok, %ProviderReservation{scheduled_contact_id: ^scheduled_id} = booking} ->
        (booking.cadence_accepted_snapshot_document || %{})["ground_station_ref"] ||
          (booking.provider_confirmed_snapshot_document || %{})["ground_station_ref"] ||
          booking.metadata["ground_station_ref"]

      _missing ->
        nil
    end
  end

  defp booked_station_ref(_contact), do: nil

  defp runtime_path(realized_contact, path) do
    source_endpoint_ref =
      effective_source_endpoint_ref(
        path.source_endpoint_ref,
        realized_contact.source_endpoint_refs
      )

    path
    |> Map.from_struct()
    |> Map.put(:source_endpoint_ref, source_endpoint_ref)
    |> put_spacecraft(
      realized_contact,
      source_endpoint_spacecraft_id(realized_contact, source_endpoint_ref)
    )
  end

  # The path's spacecraft and its SCID (a profile acceptor routes a downlink peer by it, #87).
  defp put_spacecraft(path, _realized_contact, nil),
    do:
      Map.merge(path, %{source_endpoint_spacecraft_id: nil, source_endpoint_spacecraft_scid: nil})

  defp put_spacecraft(path, realized_contact, spacecraft_id) do
    fetched =
      case realized_contact.organization_id do
        org when is_binary(org) and org != "" ->
          FleetDirectory.fetch_spacecraft(org, realized_contact.mission_id, spacecraft_id)

        _none ->
          FleetDirectory.fetch_spacecraft(realized_contact.mission_id, spacecraft_id)
      end

    scid =
      case fetched do
        {:ok, %{scid: scid}} when is_integer(scid) -> scid
        _unknown -> nil
      end

    Map.merge(path, %{
      source_endpoint_spacecraft_id: spacecraft_id,
      source_endpoint_spacecraft_scid: scid
    })
  end

  defp effective_source_endpoint_ref(source_endpoint_ref, _contact_source_endpoint_refs)
       when is_binary(source_endpoint_ref) and source_endpoint_ref != "",
       do: source_endpoint_ref

  defp effective_source_endpoint_ref(_source_endpoint_ref, [source_endpoint_ref]),
    do: source_endpoint_ref

  defp effective_source_endpoint_ref(_source_endpoint_ref, _contact_source_endpoint_refs), do: nil

  defp source_endpoint_spacecraft_id(_realized_contact, source_endpoint_ref)
       when source_endpoint_ref in [nil, ""],
       do: nil

  defp source_endpoint_spacecraft_id(realized_contact, source_endpoint_ref) do
    fetch_result =
      case realized_contact.organization_id do
        organization_id when is_binary(organization_id) and organization_id != "" ->
          FleetDirectory.fetch_source_endpoint(
            organization_id,
            realized_contact.mission_id,
            source_endpoint_ref
          )

        _other ->
          FleetDirectory.fetch_source_endpoint(realized_contact.mission_id, source_endpoint_ref)
      end

    case fetch_result do
      {:ok, source_endpoint} -> source_endpoint.spacecraft_id
      {:error, _reason} -> nil
    end
  end
end
