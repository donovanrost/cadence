defmodule Cadence.GroundNetwork.Comms.TransportBatch do
  @moduledoc """
  A run of transport ops, checked and written together in a fixed number of statements
  (QA-13401): what a change set does to a consecutive run of transports. The one-transport writers
  (`TransportStore.persist_transport/3`, `version_transport/5`, `archive_transport/4`) stay for the
  callers that touch one, and a run gives the verdicts and rows they give op by op.

  The run is, in order:

  1. *Decide, with no locks*: stations, provider bases (one lookup for each provider), what the
     archives are used by, each op's normalized transport and the profile it materializes. An op
     that fails here is `{:invalid, fields}` and takes no further part.
  2. *Lock*: every listen port the run claims, then every transport version it writes, each set in
     ascending key order (`OrderedLocks`). The locks are the ones a one-by-one write takes, so a
     run and a single write exclude each other.
  3. *Read the claims once*, after the locks, so a claim another run committed while this one
     waited is seen (`ListenClaims.start_run/3`), and the latest version number of each
     transport (numbers only: the documents were read once for the run).
  4. *Decide, in memory, op by op* (`ListenClaims.admit/4`): an op is checked against the claims as
     the ops before it left them, so two ops on one port, and a port one op frees for a later one,
     answer as they do one by one. The delivery-auth transition, the delivery binding and the
     listen allowlist are asked here too, in the order a one-by-one write asks them.
  5. *Write*: the new profiles in one statement, the transport versions in one statement, the
     archived transports' profiles retired in one, the routes of the written transports repinned in
     one pass.

  Everything runs inside the change-set transaction (the pipeline requires one). Outcomes follow
  `ConfigKind.write_batch/4`: `{:ok, document | nil}`, `{:invalid, fields}`, or `{:error, reason}`,
  after which the run stops.
  """

  alias Cadence.Fleet.ActivationParticipants
  alias Cadence.GroundNetwork.Comms.ConfigKinds.Transport, as: Kind
  alias Cadence.GroundNetwork.Comms.Contracts.Transport

  alias Cadence.GroundNetwork.Comms.{
    ListenClaims,
    OrderedLocks,
    RoutingRuleStore,
    TransportArchives,
    TransportStore
  }

  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias Cadence.GroundNetwork.LinkProfiles.Contracts.ProviderProfile
  alias Cadence.GroundNetwork.LinkProfiles.ProfileStore
  alias Cadence.Platform.ConfigFields, as: F
  alias Cadence.Platform.Missions

  @type transition :: %{
          required(:action) => :create | :update | :delete,
          required(:id) => binary(),
          required(:current) => map() | nil,
          required(:proposed) => map() | nil,
          optional(atom()) => term()
        }

  @spec write(binary(), binary(), [transition()], %{transports: %{binary() => Transport.t()}}) ::
          {:ok, [{:ok, map() | nil} | {:invalid, [map()]} | {:error, term()}]}
          | {:error, term()}
  def write(organization_id, mission_id, transitions, %{transports: existing}) do
    shared = shared(organization_id, mission_id, transitions)

    plans =
      Enum.map(transitions, &plan(organization_id, mission_id, &1, existing, shared))

    live = for {:ok, plan} <- plans, do: plan

    case live do
      [] ->
        {:ok, Enum.map(plans, &outcome_of_unplanned/1)}

      _some ->
        locked_run(organization_id, mission_id, plans, live)
    end
  end

  # --- 1. decide, no locks ---------------------------------------------------------------------

  # What the whole run needs once: the stations its documents name, the provider bases, and what
  # each archived transport is used by.
  defp shared(organization_id, mission_id, transitions) do
    docs = for %{proposed: %{} = doc} <- transitions, do: doc

    station_ids =
      for %{"ground_station_id" => id} <- docs, is_binary(id), uniq: true, do: id

    stations =
      case station_ids do
        [] ->
          MapSet.new()

        ids ->
          organization_id
          |> GroundStationStore.fetch_ground_stations(mission_id, ids)
          |> MapSet.new(& &1.ground_station_id)
      end

    providers =
      for %{"origin" => "provider_managed"} = doc <- docs, do: doc["mission_provider_id"]

    deletes = for %{action: :delete, id: id} <- transitions, do: id

    uses =
      case deletes do
        [] -> %{}
        ids -> ActivationParticipants.uses(organization_id, mission_id, {:transport, ids}, [])
      end

    %{
      stations: stations,
      bases: Transports.bases(organization_id, mission_id, providers),
      uses: uses
    }
  end

  defp plan(_org, _mission, %{action: :delete} = transition, existing, shared) do
    case Kind.archive_refusal(
           transition.id,
           transition.current,
           Map.get(shared.uses, transition.id)
         ) do
      :ok ->
        case Map.fetch(existing, transition.id) do
          {:ok, current} ->
            {:ok,
             %{
               transition: transition,
               previous: current,
               transport: TransportStore.archived_version(current),
               profile: nil
             }}

          :error ->
            {:error, :transport_not_found}
        end

      {:error, fields} ->
        {:invalid, fields}
    end
  end

  defp plan(org, mission, transition, existing, shared) do
    doc = transition.proposed

    with :ok <- station(doc, shared.stations),
         {:ok, previous, transport} <- candidate(org, mission, transition, existing),
         {:ok, normalized} <- normalize(org, doc, transport, shared.bases),
         {:ok, profile} <- materialized(org, normalized) do
      {:ok,
       %{
         transition: transition,
         previous: previous,
         transport: normalized,
         profile: profile
       }}
    end
  end

  defp station(%{"ground_station_id" => station}, stations) when is_binary(station) do
    if MapSet.member?(stations, station),
      do: :ok,
      else: {:invalid, [F.error("ground_station_id", "That ground station doesn't exist")]}
  end

  defp station(_doc, _stations), do: :ok

  # The transport `write/7` builds for the op.
  defp candidate(org, mission, %{action: :create} = transition, _existing) do
    transport =
      transition.proposed
      |> Kind.attrs()
      |> Map.merge(%{
        transport_id: transition.id,
        organization_id: org,
        mission_id: mission,
        version: 1
      })
      |> Transport.new()

    {:ok, nil, transport}
  end

  defp candidate(_org, mission, %{action: :update} = transition, existing) do
    case Map.fetch(existing, transition.id) do
      {:ok, current} ->
        attrs =
          transition.proposed
          |> Kind.attrs()
          |> Map.merge(%{mission_id: mission})
          |> Transport.new()
          |> Map.from_struct()
          |> Map.take(Kind.field_atoms())

        {:ok, current, current_next(current, attrs)}

      :error ->
        {:error, :transport_not_found}
    end
  end

  defp current_next(current, attrs) do
    {:ok, next} = TransportStore.next_version(current, attrs)
    next
  end

  # `validate/6`'s verdict on the configuration and `persist_transport/3`'s normalization, from
  # one derivation: a direct transport's settings, a provider-managed transport's derived
  # configuration.
  defp normalize(org, %{"origin" => "provider_managed"} = doc, transport, bases) do
    case Map.fetch(bases, doc["mission_provider_id"]) do
      :error ->
        {:invalid, [F.error("mission_provider_id", "Choose a provider.")]}

      {:ok, {:error, reason}} ->
        {:invalid, refusals(reason)}

      {:ok, {:ok, basis}} ->
        case TransportStore.prepare_transport(org, transport, provider_transport_basis: basis) do
          {:ok, normalized} -> {:ok, normalized}
          {:error, reason} -> {:invalid, refusals(reason)}
        end
    end
  end

  defp normalize(org, %{"origin" => "direct"} = doc, transport, _bases) do
    with {:ok, _configuration} <- direct(doc) do
      case TransportStore.prepare_transport(org, transport, []) do
        {:ok, normalized} -> {:ok, normalized}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  defp normalize(org, _doc, transport, _bases) do
    case TransportStore.prepare_transport(org, transport, []) do
      {:ok, normalized} -> {:ok, normalized}
      {:error, reason} -> {:error, reason}
    end
  end

  defp direct(doc) do
    case Kind.direct_configuration(doc) do
      {:ok, configuration} -> {:ok, configuration}
      {:error, fields} -> {:invalid, fields}
    end
  end

  defp refusals(reason),
    do: reason |> Transports.derive_errors() |> Enum.map(&Kind.validation_error/1)

  # The profile a transport without one materializes (nil: archives, or one it already has).
  defp materialized(org, %Transport{} = transport) do
    case TransportStore.materialized_profile(transport) do
      {:ok, nil} -> {:ok, nil}
      {:ok, %ProviderProfile{} = profile} -> {:ok, %{profile | organization_id: org}}
      {:error, reason} -> {:error, reason}
    end
  end

  # An op that never reached the run (refused before it, or the store could not find it).
  defp outcome_of_unplanned({:invalid, fields}), do: {:invalid, fields}
  defp outcome_of_unplanned({:error, reason}), do: Kind.store_refusal(reason)

  # --- 2 to 5: lock, read the claims once, decide in memory, write ------------------------------

  defp locked_run(org, mission, plans, live) do
    ports =
      live
      |> Enum.flat_map(&claimed_configurations/1)
      |> ListenClaims.ports()

    ids = Enum.map(live, & &1.transition.id)

    with :ok <- OrderedLocks.acquire(Enum.map(ports, &OrderedLocks.port_name/1)),
         run = ListenClaims.start_run(mission, ports),
         :ok <- OrderedLocks.acquire(Enum.map(ids, &OrderedLocks.version_name(mission, &1))) do
      latest = TransportStore.latest_version_numbers(org, mission, ids)
      {outcomes, accepted} = decide(org, mission, plans, run, latest)
      write_accepted(org, mission, outcomes, accepted)
    end
  end

  # The transport's own configuration, and its profile's: both are claims.
  defp claimed_configurations(%{transport: transport, profile: profile}) do
    [
      TransportStore.claimed_endpoint_configuration(transport)
      | List.wrap(profile && profile_configuration(profile))
    ]
  end

  defp profile_configuration(%ProviderProfile{lifecycle_state: :active, configuration: config}),
    do: config

  defp profile_configuration(_profile), do: nil

  defp decide(org, mission, plans, run, latest) do
    mission_check = Missions.fetch_mission(org, mission)

    {outcomes, _run, accepted, _halted?} =
      Enum.reduce(plans, {[], run, [], false}, fn
        _plan, {_outcomes, _run, _accepted, true} = state ->
          state

        {:invalid, fields}, {outcomes, run, accepted, false} ->
          {[{:invalid, fields} | outcomes], run, accepted, false}

        {:error, reason}, {outcomes, run, accepted, false} ->
          {[Kind.store_refusal(reason) | outcomes], run, accepted, true}

        {:ok, plan}, {outcomes, run, accepted, false} ->
          case admit(org, mission_check, plan, run, Map.get(latest, plan.transition.id)) do
            {:ok, run} ->
              {[:accepted | outcomes], run, [plan | accepted], false}

            {:invalid, fields} ->
              {[{:invalid, fields} | outcomes], run, accepted, false}

            {:error, reason} ->
              {[Kind.store_refusal(reason) | outcomes], run, accepted, true}
          end
      end)

    {Enum.reverse(outcomes), Enum.reverse(accepted)}
  end

  # One op, in the order a one-by-one write checks it.
  defp admit(_org, {:error, reason}, _plan, _run, _latest), do: {:error, reason}

  defp admit(_org, {:ok, _mission}, plan, run, latest_version) do
    %{transition: %{id: id}, transport: transport, previous: previous, profile: profile} = plan

    with :ok <- unchanged(previous, latest_version),
         {:ok, run} <-
           admit_claims(
             run,
             id,
             TransportStore.claimed_endpoint_configuration(transport),
             profile
           ),
         :ok <- TransportStore.delivery_transition(previous, transport, []),
         :ok <- TransportStore.delivery_binding(transport),
         :ok <- allowlist(profile) do
      {:ok, run}
    end
  end

  # The version this op was decided against is still the latest one under the version lock;
  # otherwise another writer got there first and the op is refused, never silently merged.
  # A version is immutable: the same number is the same document, so the document the run decided
  # on is the latest one and is not read again.
  defp unchanged(nil, nil), do: :ok
  defp unchanged(%Transport{version: version}, version), do: :ok
  defp unchanged(_previous, _latest_version), do: {:error, :transport_changed}

  defp admit_claims(run, id, configuration, profile) do
    case ListenClaims.admit(run, id, configuration, profile && profile_configuration(profile)) do
      {:ok, run} -> {:ok, run}
      {:error, {reason, _endpoint}} -> {:invalid, [Kind.claim_error(reason)]}
    end
  end

  defp allowlist(nil), do: :ok
  defp allowlist(profile), do: ProfileStore.listen_allowlist(profile)

  defp write_accepted(_org, _mission, outcomes, []), do: {:ok, finish(outcomes, [])}

  defp write_accepted(org, mission, outcomes, accepted) do
    {stored, profiles} = with_profiles(accepted)
    {archives, versions} = Enum.split_with(stored, &(&1.lifecycle_state == :archived))

    with :ok <- ProfileStore.insert_materialized(org, profiles),
         {:ok, inserted} <- TransportStore.insert_versions(versions),
         :ok <- TransportArchives.insert(org, mission, archives),
         written = in_order(stored, inserted),
         :ok <- retire(org, mission, accepted),
         :ok <- repin(written),
         :ok <- publish(org, mission, written) do
      {:ok, finish(outcomes, Enum.zip(accepted, written))}
    else
      {:error, reason} -> {:ok, failed(outcomes, reason)}
    end
  end

  # What was written, in the run's order: an archive is the struct that was copied, a new version
  # is what the store read back.
  defp in_order(stored, inserted) do
    {written, []} =
      Enum.map_reduce(stored, inserted, fn
        %Transport{lifecycle_state: :archived} = archive, rest -> {archive, rest}
        _version, [next | rest] -> {next, rest}
      end)

    written
  end

  # A new transport version points at the profile materialized for it.
  defp with_profiles(accepted) do
    Enum.map_reduce(accepted, [], fn
      %{transport: transport, profile: nil}, profiles ->
        {transport, profiles}

      %{transport: transport, profile: profile}, profiles ->
        {%{transport | materialized_provider_profile_id: profile.provider_profile_id},
         [profile | profiles]}
    end)
    |> then(fn {stored, profiles} -> {stored, Enum.reverse(profiles)} end)
  end

  # The profile an archived transport held goes with it, in the same transaction.
  defp retire(org, mission, accepted) do
    owners =
      for %{transport: %{lifecycle_state: :archived}, previous: %{} = previous} <- accepted,
          is_binary(previous.materialized_provider_profile_id),
          previous.materialized_provider_profile_id != "",
          into: %{},
          do: {previous.materialized_provider_profile_id, previous.transport_id}

    ProfileStore.retire_materialized(org, mission, owners)
  end

  defp repin(written) do
    written
    |> Enum.filter(&(&1.lifecycle_state == :active))
    |> RoutingRuleStore.repin_active_transport_routes_many()
  end

  defp publish(org, mission, written) do
    if Enum.any?(written, &mtls?/1),
      do: TransportStore.publish_configuration_changed(org, mission)

    :ok
  end

  defp mtls?(%Transport{configuration: %{"delivery_auth" => "mtls"}}), do: true
  defp mtls?(_transport), do: false

  # The decided outcomes, with the accepted ops filled in by what was stored.
  defp finish(outcomes, written) do
    {done, _rest} =
      Enum.map_reduce(outcomes, written, fn
        :accepted, [{%{transport: %{lifecycle_state: :archived}}, _stored} | rest] ->
          {{:ok, nil}, rest}

        :accepted, [{_plan, stored} | rest] ->
          {{:ok, Kind.document(stored)}, rest}

        outcome, rest ->
          {outcome, rest}
      end)

    done
  end

  # The write itself failed: the ops that were refused before it keep their verdicts, the first
  # accepted op carries the refusal and the run stops there.
  defp failed(outcomes, reason) do
    {refused, _accepted} = Enum.split_while(outcomes, &(&1 != :accepted))
    refused ++ [Kind.store_refusal(reason)]
  end
end
