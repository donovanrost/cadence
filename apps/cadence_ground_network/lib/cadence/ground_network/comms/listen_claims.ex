defmodule Cadence.GroundNetwork.Comms.ListenClaims do
  @moduledoc """
  SAFETY (multi-tenant isolation, director/lead 11-16): a listen-mode host:port belongs to ONE
  mission. A provider's TCP connection says nothing about which mission it serves; a listener
  routes an accepted peer among its own mission's contacts only (by the first frame's SCID, or
  as its single peer). If two missions listened on one host:port, one mission's pass could be
  taken by the other's listener and its telemetry stored as the other mission's spacecraft.

  Claims span every organization and come from the latest active transport or provider profile
  versions. A shared claim carries the stable transport ID, or the profile ID for a standalone
  profile. Plaintext Shared admits one binding. Distinct bindings can share an endpoint with
  mTLS and a common bind address and ownership mode.

  - at save: `guard/3` around a provider-profile or transport write, under a per-port advisory
    lock so two missions saving at once can't both pass;
  - at contact start: `check_paths/2` over each path's pinned provider bindings.

  The refusal is `{:listen_endpoint_claimed, %{host, port}}` and never names the other mission:
  it may be another organization's.
  """

  import Ecto.Query
  import Cadence.GroundNetwork.Comms.ListenClaims.Columns, only: [claim_configuration: 1]

  alias Cadence.Flight.Comms.ListenEndpoint
  alias Cadence.GroundNetwork.Comms.Contracts.ListenerChoice
  alias Cadence.GroundNetwork.Comms.TransportRow
  alias Cadence.GroundNetwork.LinkProfiles.ProfileStore
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo

  @loopback_hosts ["localhost", "127.0.0.1"]

  @type endpoint :: %{host: binary(), port: pos_integer()}
  @type reason :: {atom(), endpoint()}

  @doc "The words a form shows for a refused endpoint (class-level; names no mission)."
  @spec message() :: binary()
  def message,
    do: "Another mission already listens on this host and port. Choose a different port."

  @doc """
  The listen endpoint a provider configuration binds, or nil: only `mode: listen` with a fixed
  port claims one (port 0 asks the OS for a free port).
  """
  @spec endpoint(term()) :: endpoint() | nil
  def endpoint(configuration) when is_map(configuration) do
    with mode when mode in ["listen", :listen] <- get(configuration, :mode),
         {:ok, port} <- port(get(configuration, :port)) do
      %{host: host(get(configuration, :host)), port: port}
    else
      _not_listening -> nil
    end
  end

  def endpoint(_configuration), do: nil

  @doc """
  `:ok` unless another mission claims an endpoint overlapping `endpoint` (nil: nothing to
  check).
  """
  @spec check(binary(), endpoint() | nil) :: :ok | {:error, reason()}
  def check(_mission_id, nil), do: :ok

  def check(mission_id, endpoint) when is_binary(mission_id),
    do: check_mission(mission_id, endpoint, claims(endpoint.port))

  @doc "Checks the proposed configuration against current claims, before the write's locked check."
  def check_configuration(mission_id, configuration, owner) do
    case claim(mission_id, configuration, owner) do
      nil -> :ok
      candidate -> check_candidate(candidate, claims(candidate.endpoint.port))
    end
  end

  @doc """
  Runs `write` (a fun returning `{:ok, _} | {:error, _}`) only if `configuration`'s listen
  endpoint, if any, isn't another mission's, holding the port's advisory lock until the write
  commits. An inactive write (a tombstone, an archive) claims nothing and isn't checked.
  """
  @spec guard(binary(), term(), (-> {:ok, term()} | {:error, term()}), term()) ::
          {:ok, term()} | {:error, term()}
  def guard(mission_id, configuration, write, owner \\ nil) when is_function(write, 0) do
    case claim(mission_id, configuration, owner) do
      nil ->
        write.()

      candidate ->
        Repo.transaction(fn -> locked_write(candidate, write) end)
    end
  end

  defp locked_write(%{endpoint: %{port: port}} = candidate, write) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", ["listen_port:#{port}"])

    with :ok <- check_candidate(candidate, claims(port)),
         {:ok, result} <- write.() do
      result
    else
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  @typedoc "The claims of one batched run: what is held on its ports, as each op in order leaves it."
  @opaque run :: %{
            mission_id: binary(),
            by_port: %{pos_integer() => [map()]},
            held: %{binary() => [pos_integer()]}
          }

  @doc """
  The ports a configuration claims, for the locks of a batched run: `[]` for one that listens on no
  fixed port.
  """
  @spec ports([term()]) :: [pos_integer()]
  def ports(configurations) do
    configurations
    |> Enum.flat_map(fn configuration ->
      case endpoint(configuration) do
        nil -> []
        %{port: port} -> [port]
      end
    end)
    |> Enum.uniq()
  end

  @doc """
  Starts a batched run (QA-13401): the claims held on `ports` now. A transport of the run keeps
  what it holds until its own op replaces it (`admit/4`, `release/2`), so an op sees what the ones
  before it left and what the ones after it have not yet changed, as one by one. The caller holds
  the ports' locks (`OrderedLocks`) before reading, so what another run committed while it waited
  is seen, as `guard/4` sees it.
  """
  @spec start_run(binary(), [pos_integer()]) :: run()
  def start_run(mission_id, ports) do
    claims = claims_on_ports(ports)

    # `held` lists the ports each transport holds a claim on, so an op releases its own claims
    # without scanning every port of the run.
    held =
      for %{projected?: false, owner: {:transport, id}} = claim <- claims,
          claim.mission_id == mission_id,
          reduce: %{} do
        held -> Map.update(held, id, [claim.endpoint.port], &[claim.endpoint.port | &1])
      end

    %{mission_id: mission_id, by_port: Enum.group_by(claims, & &1.endpoint.port), held: held}
  end

  @doc """
  Admits (or refuses) the next op of a batched run: transport `id` would hold `configuration`, and
  its materialized profile `profile_configuration` (nil: the op claims nothing, as an archive).
  Both are checked as `guard/4` checks them, in the order a one-by-one write checks them, against
  the claims as the ops before this one left them. An admitted op replaces what the transport held;
  a refused one leaves the run as it was.
  """
  @spec admit(run(), binary(), term(), term()) :: {:ok, run()} | {:error, reason()}
  def admit(%{mission_id: mission_id, by_port: by_port} = run, id, configuration, profile) do
    owner = {:transport, id}
    candidate = claim(mission_id, configuration, owner)

    with :ok <- check_run_claim(candidate, by_port),
         :ok <- check_run_claim(claim(mission_id, profile, owner), by_port) do
      {:ok, run |> release(id) |> hold(candidate)}
    end
  end

  @doc "A transport of the run that holds nothing from here on (an archive, or a moved port)."
  @spec release(run(), binary()) :: run()
  def release(%{by_port: by_port, held: held} = run, id) do
    owner = {:transport, id}

    by_port =
      held
      |> Map.get(id, [])
      |> Enum.uniq()
      |> Enum.reduce(by_port, fn port, by_port ->
        Map.update(by_port, port, [], fn claims ->
          Enum.reject(claims, &(&1.owner == owner and not &1.projected?))
        end)
      end)

    %{run | by_port: by_port, held: Map.delete(held, id)}
  end

  defp hold(run, nil), do: run

  defp hold(
         %{by_port: by_port, held: held, mission_id: mission_id} = run,
         %{endpoint: %{port: port}, owner: {:transport, id}} = claim
       ) do
    # Only this run's mission holds claims through its transports.
    true = claim.mission_id == mission_id

    %{
      run
      | by_port: Map.update(by_port, port, [claim], &[claim | &1]),
        held: Map.update(held, id, [port], &[port | &1])
    }
  end

  defp check_run_claim(nil, _by_port), do: :ok

  defp check_run_claim(%{endpoint: %{port: port}} = candidate, by_port),
    do: check_candidate(candidate, Map.get(by_port, port, []))

  @doc "Checks new claims together with the other staged transport claims on those ports."
  def check_staged(mission_id, proposed, request) do
    staged_by_owner =
      Map.new(proposed, fn {owner, config} -> {owner, claim(mission_id, config, owner)} end)

    staged_by_port =
      staged_by_owner
      |> Map.values()
      |> Enum.reject(&is_nil/1)
      |> Enum.group_by(& &1.endpoint.port)

    persisted_by_port =
      staged_by_port |> Map.keys() |> claims_on_ports() |> Enum.group_by(& &1.endpoint.port)

    position = Map.new(request, fn {index, owner} -> {owner, index} end)

    Enum.find_value(request, :ok, fn {index, owner} ->
      with %{endpoint: %{port: port}} = candidate <- Map.get(staged_by_owner, owner),
           existing =
             staged_persisted(
               Map.get(persisted_by_port, port, []),
               staged_by_owner,
               mission_id,
               position,
               index
             ),
           staged = Enum.filter(staged_by_port[port], &(Map.get(position, &1.owner, -1) < index)),
           {:error, reason} <- check_shared_at_stage(candidate, existing ++ staged) do
        {:error, index, reason}
      else
        _accepted -> nil
      end
    end)
  end

  # Another operation can release a claim before this one. The write checks the same endpoint
  # against the actual rows under the lock, so applying in a different order fails safely.
  defp staged_persisted(claims, staged, mission_id, position, index) do
    Enum.reject(claims, fn claim ->
      claim.mission_id == mission_id and Map.has_key?(staged, claim.owner) and
        Map.get(position, claim.owner, -1) < index
    end)
  end

  defp check_shared_at_stage(candidate, claims) do
    overlapping = Enum.filter(claims, &collides?(&1, candidate))

    if candidate.shared? or Enum.any?(overlapping, &(&1.shared? and not &1.projected?)),
      do: check_overlapping(candidate, overlapping),
      else: :ok
  end

  defp check_candidate(candidate, claims) do
    check_overlapping(candidate, Enum.filter(claims, &collides?(&1, candidate)))
  end

  defp check_overlapping(candidate, overlapping) do
    with :ok <- exclusive_mission(candidate.mission_id, candidate.endpoint, overlapping),
         :ok <- shared_allowlist(candidate) do
      Enum.find_value(overlapping, :ok, &conflict_result(candidate, &1))
    end
  end

  defp conflict_result(candidate, other) do
    case conflict(candidate, other) do
      nil -> nil
      reason -> {:error, {reason, candidate.endpoint}}
    end
  end

  defp shared_allowlist(%{shared?: true, configuration: config, endpoint: endpoint}) do
    case ListenerChoice.check_allowlist(config) do
      :ok -> :ok
      {:error, reason} -> {:error, {reason, endpoint}}
    end
  end

  defp shared_allowlist(_claim), do: :ok

  defp conflict(_candidate, %{projected?: true}), do: nil

  defp conflict(%{owner: owner}, %{owner: owner}) when not is_nil(owner), do: nil

  defp conflict(a, b) when a.shared? or b.shared?, do: shared_conflict(a, b)
  defp conflict(a, b) when a.mode != b.mode, do: :listen_endpoint_mode_mismatch
  defp conflict(_a, _b), do: nil

  defp shared_conflict(a, b) when a.shared? != b.shared?, do: :listen_endpoint_listener_mismatch

  defp shared_conflict(a, b) when a.mode == :plaintext or b.mode == :plaintext,
    do: :shared_listener_requires_mtls

  defp shared_conflict(a, b) when a.bind != b.bind, do: :shared_listener_bind_mismatch
  defp shared_conflict(_a, _b), do: nil

  defp collides?(a, b) do
    if a.shared? or b.shared?,
      do: overlaps?(a.bind, b.bind),
      else: overlaps?(a.endpoint, b.endpoint)
  end

  defp claims(port), do: claims_on_ports([port])

  defp claims_on_ports([]), do: []

  defp claims_on_ports(ports),
    do: (ports |> profile_claims() |> current_projections()) ++ transport_claims(ports)

  # A materialized profile claims its endpoint only while it is the one its transport's latest
  # version points at (QA-13601): an update writes a new profile and leaves the old one stored for
  # the contacts booked on it, but the old one no longer holds the port. A projection whose
  # transport can't be found stays a claim (fail closed).
  defp current_projections(claims) do
    case Enum.filter(claims, & &1.projected?) do
      [] ->
        claims

      projected ->
        current = current_profiles(projected)

        Enum.filter(claims, &current_projection?(&1, current))
    end
  end

  defp current_projection?(%{projected?: true, owner: {:transport, id}} = claim, current) do
    case Map.fetch(current, {claim.mission_id, id}) do
      {:ok, profile_id} -> profile_id == claim.source_id
      :error -> true
    end
  end

  defp current_projection?(_claim, _current), do: true

  defp current_profiles(projected) do
    pairs = projected |> Enum.map(&{&1.mission_id, elem(&1.owner, 1)}) |> Enum.uniq()
    {missions, ids} = Enum.unzip(pairs)

    from(row in TransportRow,
      where:
        fragment(
          "(?, ?) IN (SELECT m, t FROM unnest(?::text[], ?::text[]) AS u(m, t))",
          row.mission_id,
          row.transport_id,
          ^missions,
          ^ids
        ),
      distinct: [row.mission_id, row.transport_id],
      order_by: [row.mission_id, row.transport_id, desc: row.version],
      select: {{row.mission_id, row.transport_id}, row.materialized_provider_profile_id}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp check_mission(mission_id, endpoint, claims) do
    exclusive_mission(
      mission_id,
      endpoint,
      Enum.filter(claims, &overlaps?(&1.endpoint, endpoint))
    )
  end

  defp exclusive_mission(mission_id, endpoint, claims) do
    if Enum.any?(claims, &(&1.mission_id != mission_id)),
      do: {:error, {:listen_endpoint_claimed, endpoint}},
      else: :ok
  end

  defp check_path(nil), do: :ok

  defp check_path(%{mission_id: mission_id, endpoint: endpoint, mode: mode} = pinned) do
    overlaps = Enum.filter(claims(endpoint.port), &collides?(pinned, &1))

    with :ok <- exclusive_mission(mission_id, endpoint, overlaps) do
      if Enum.any?(overlaps, &(not &1.projected? and &1.mode != mode)),
        do: {:error, {:listen_endpoint_mode_mismatch, endpoint}},
        else: :ok
    end
  end

  @doc """
  `check/2` for every listen binding on a contact's paths (fail closed at start). A refusal also
  names the binding (`provider_binding_id`) and its transport (`transport_id` and
  `transport_name`, from the binding's metadata; nil when unknown), so the start failure can say
  which transport's port to change.
  """
  @spec check_paths(binary(), [map()]) :: :ok | {:error, reason()}
  def check_paths(mission_id, paths) when is_binary(mission_id) and is_list(paths) do
    paths
    |> Enum.flat_map(&(Map.get(&1, :provider_bindings) || []))
    |> Enum.reduce_while(:ok, fn binding, :ok ->
      config = Map.get(binding, :configuration) || %{}

      case check_path(claim(mission_id, config, nil)) do
        :ok ->
          {:cont, :ok}

        {:error, {reason, endpoint}} ->
          {:halt, {:error, {reason, Map.merge(endpoint, binding_ref(binding))}}}
      end
    end)
  end

  defp binding_ref(binding) do
    metadata = Map.get(binding, :metadata) || %{}

    %{
      provider_binding_id: Map.get(binding, :provider_binding_id),
      transport_id: metadata["materialized_from_transport_id"],
      transport_name: metadata["display_name"]
    }
  end

  defp profile_claims(ports),
    do: ports |> ProfileStore.latest_provider_profiles_on_ports() |> claimed_endpoints(:profile)

  # Transports mentioning `port`, at their LATEST version: only one that is
  # still active and still listens there claims it.
  defp transport_claims(ports) do
    port_text = Enum.map(ports, &Integer.to_string/1)

    candidates =
      from(row in TransportRow,
        where: fragment("?->'value'->>'port'", row.configuration) in ^port_text,
        select: %{mission_id: row.mission_id, transport_id: row.transport_id},
        distinct: true
      )

    from(row in TransportRow,
      join: candidate in subquery(candidates),
      on: candidate.mission_id == row.mission_id and candidate.transport_id == row.transport_id,
      distinct: [row.mission_id, row.transport_id],
      order_by: [row.mission_id, row.transport_id, desc: row.version],
      select: %{
        mission_id: row.mission_id,
        owner_id: row.transport_id,
        lifecycle_state: row.lifecycle_state,
        configuration: claim_configuration(row.configuration)
      }
    )
    |> Repo.all()
    |> Enum.map(&%{&1 | configuration: JsonDocument.unwrap_value(&1.configuration)})
    |> claimed_endpoints(:transport)
  end

  defp claimed_endpoints(latest_rows, kind) do
    for %{lifecycle_state: state, configuration: configuration} = row <- latest_rows,
        state in ["active", :active],
        entry = claim(row.mission_id, configuration, claim_owner(row, kind)),
        do: %{
          entry
          | projected?: is_binary(Map.get(row, :materialized_transport)),
            source_id: row.owner_id
        }
  end

  defp claim_owner(%{materialized_transport: id}, _kind) when is_binary(id), do: {:transport, id}
  defp claim_owner(row, kind), do: {kind, row.owner_id}

  defp claim(mission_id, configuration, owner) do
    if endpoint = endpoint(configuration) do
      %{
        mission_id: mission_id,
        owner: owner,
        projected?: false,
        endpoint: endpoint,
        bind: ListenEndpoint.bind(get(configuration, :host), endpoint.port),
        mode: auth_mode(configuration),
        shared?: ListenerChoice.shared?(configuration),
        configuration: configuration,
        source_id: nil
      }
    end
  end

  defp auth_mode(configuration) do
    if get(configuration, :delivery_auth) in ["mtls", :mtls], do: :mtls, else: :plaintext
  end

  # Two binds collide on the same port when either is a wildcard or both name the same host.
  @doc """
  Whether two listen endpoints collide on the node: the same port, and the same host or either
  a wildcard. The claim check's own comparison; planning's listener overlap uses it too (#361).
  """
  @spec overlaps?(endpoint(), endpoint()) :: boolean()
  defdelegate overlaps?(claim, endpoint), to: ListenEndpoint

  defp get(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))

  defp port(port) when is_integer(port) and port > 0 and port <= 65_535, do: {:ok, port}

  defp port(port) when is_binary(port) do
    case Integer.parse(String.trim(port)) do
      {value, ""} -> port(value)
      _other -> :error
    end
  end

  defp port(_port), do: :error

  defp host(host) when is_binary(host) do
    case String.downcase(String.trim(host)) do
      loopback when loopback in @loopback_hosts -> "127.0.0.1"
      other -> other
    end
  end

  defp host(nil), do: "127.0.0.1"
  defp host(host), do: to_string(host)
end
