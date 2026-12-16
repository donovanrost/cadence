defmodule Cadence.GroundNetwork.Comms do
  @moduledoc """
  Transports, routing rules and uplink resolution: how a mission's spacecraft are reached.

  The top module of the Comms feature. Other layers ask it (and read the `Contracts` value types);
  the stores behind it are internal. Ground stations are their own feature,
  `Cadence.GroundNetwork.GroundStations`.

  Scoped, read-only questions about a mission's delivery bindings come first. A delivery binding is a provider-managed transport. `transport/3` is the current active version
  of one, for the listener authorization control derives. `check_binding/5` asks whether the
  binding has a live credential generation (a transport version is not materialized into a TLS
  listener without one).
  """

  alias Cadence.GroundNetwork.Comms.ConfigKinds.SpacecraftRoute
  alias Cadence.GroundNetwork.Comms.Contracts.ListenerTransport
  alias Cadence.GroundNetwork.Comms.Contracts.RoutingRule
  alias Cadence.GroundNetwork.Comms.Contracts.Transport
  alias Cadence.GroundNetwork.Comms.FramingDrift
  alias Cadence.GroundNetwork.Comms.ListenClaims
  alias Cadence.GroundNetwork.Comms.RoutingRuleStore
  alias Cadence.GroundNetwork.Comms.TransportKind
  alias Cadence.GroundNetwork.Comms.Transports
  alias Cadence.GroundNetwork.Comms.TransportStore
  alias Cadence.GroundNetwork.Comms.UplinkResolution
  alias Cadence.GroundNetwork.ProviderDeliveryCredentials
  alias Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.CredentialGeneration
  alias Cadence.GroundNetwork.ProviderDeliveryGenerations
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Repo

  @timeout 5_000

  @doc "The binding's current transport version when it is active, else `{:error, :wrong_binding}`."
  @spec transport(binary(), binary(), binary()) ::
          {:ok, ListenerTransport.t()} | {:error, :wrong_binding}
  def transport(org, mission, binding) do
    case Repo.query(
           """
           SELECT lifecycle_state, origin, mission_provider_id, configuration
           FROM ground_network.comms_transports
           WHERE organization_id = $1 AND mission_id = $2 AND transport_id = $3
           ORDER BY version DESC
           LIMIT 1
           """,
           [org, mission, binding],
           timeout: @timeout
         ) do
      {:ok, %{rows: [["active", origin, provider, configuration]]}} ->
        {:ok,
         %ListenerTransport{
           origin: origin,
           mission_provider_id: provider,
           configuration: JsonDocument.unwrap_value(configuration)
         }}

      _unavailable ->
        {:error, :wrong_binding}
    end
  end

  @doc """
  `:ok` when the binding's credential is live: an active provider and grant and an unexpired
  generation. Anything else is `{:error, :delivery_binding_unavailable}`.
  """
  @spec check_binding(term(), term(), term(), term(), term()) ::
          :ok | {:error, :delivery_binding_unavailable}
  def check_binding(org, mission, provider, binding, ref)
      when is_binary(org) and is_binary(mission) and is_binary(provider) and is_binary(binding) and
             is_binary(ref) do
    with {:ok, leaves} <-
           ProviderDeliveryGenerations.generations(org, mission, provider, binding, ref) do
      now = DateTime.utc_now()

      if Enum.any?(leaves, &CredentialGeneration.live?(&1, now)),
        do: :ok,
        else: {:error, :delivery_binding_unavailable}
    end
  end

  def check_binding(_org, _mission, _provider, _binding, _ref),
    do: {:error, :delivery_binding_unavailable}

  @doc "A mission's transports (latest versions); archived ones only with `include_archived: true` (U82)."
  @spec list_transports(binary(), binary(), keyword()) :: [Transport.t()]
  def list_transports(organization_id, mission_id, opts \\ []),
    do: TransportStore.list_transports(organization_id, mission_id, opts)

  @doc "One transport, current version."
  @spec fetch_transport(binary(), binary(), binary()) :: {:ok, Transport.t()} | {:error, term()}
  def fetch_transport(organization_id, mission_id, transport_id),
    do: TransportStore.fetch_transport(organization_id, mission_id, transport_id)

  @doc "Fetches the active latest versions for one bounded transport batch in one query."
  @spec fetch_transports(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => Transport.t()}} | {:error, :batch_bounds_exceeded}
  def fetch_transports(organization_id, mission_id, transport_ids),
    do: TransportStore.fetch_transports(organization_id, mission_id, transport_ids)

  @doc "One transport at one version."
  @spec fetch_transport_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, Transport.t()} | {:error, term()}
  def fetch_transport_version(organization_id, mission_id, transport_id, version),
    do: TransportStore.fetch_transport_version(organization_id, mission_id, transport_id, version)

  @doc "Exact mission transport versions keyed by `{id, version}`."
  def fetch_transport_versions(organization_id, mission_id, keys),
    do: TransportStore.fetch_transport_versions(organization_id, mission_id, keys)

  @doc "Latest applied transport pins and lifecycle states for route resolution."
  def current_route_pins(organization_id, mission_id, ids),
    do: TransportStore.current_route_pins(organization_id, mission_id, ids)

  @doc "Checks a new booking's applied transport pin under the version-write lock."
  def lock_booking_pin(organization_id, mission_id, transport_id, version),
    do: TransportStore.lock_booking_pin(organization_id, mission_id, transport_id, version)

  @doc "A mission's routing rules."
  @spec list_routing_rules(binary(), binary()) :: [RoutingRule.t()]
  def list_routing_rules(organization_id, mission_id),
    do: RoutingRuleStore.list_routing_rules(organization_id, mission_id)

  @doc "One spacecraft's routing rules."
  @spec list_routing_rules_for_spacecraft(binary(), binary(), binary()) :: [RoutingRule.t()]
  def list_routing_rules_for_spacecraft(organization_id, mission_id, spacecraft_id),
    do:
      RoutingRuleStore.list_routing_rules_for_spacecraft(
        organization_id,
        mission_id,
        spacecraft_id
      )

  @doc "Routing rules by spacecraft id."
  @spec list_routing_rules_for_spacecrafts(binary(), binary(), [binary()]) :: %{
          binary() => [map()]
        }
  def list_routing_rules_for_spacecrafts(organization_id, mission_id, spacecraft_ids),
    do:
      RoutingRuleStore.list_routing_rules_for_spacecrafts(
        organization_id,
        mission_id,
        spacecraft_ids
      )

  @doc "One routing rule."
  @spec fetch_routing_rule(binary(), binary(), binary()) ::
          {:ok, RoutingRule.t()} | {:error, term()}
  def fetch_routing_rule(organization_id, mission_id, routing_rule_id),
    do: RoutingRuleStore.fetch_routing_rule(organization_id, mission_id, routing_rule_id)

  @doc "Active profile-route counts per rule for spacecraft on one profile version."
  @spec profile_route_counts(binary(), binary(), binary(), pos_integer()) :: %{
          binary() => non_neg_integer()
        }
  def profile_route_counts(organization_id, mission_id, spacecraft_type_id, version),
    do:
      RoutingRuleStore.profile_route_counts(
        organization_id,
        mission_id,
        spacecraft_type_id,
        version
      )

  @doc "The first `limit` route names of one profile rule, by name."
  @spec profile_route_samples(
          binary(),
          binary(),
          binary(),
          pos_integer(),
          binary(),
          pos_integer()
        ) ::
          [binary()]
  def profile_route_samples(
        organization_id,
        mission_id,
        spacecraft_type_id,
        version,
        rule_id,
        limit
      ),
      do:
        RoutingRuleStore.profile_route_samples(
          organization_id,
          mission_id,
          spacecraft_type_id,
          version,
          rule_id,
          limit
        )

  @doc "Readiness counts across the active fleet's materialized profile and extra route legs."
  def readiness_counts(organization_id, mission_id),
    do: RoutingRuleStore.readiness_counts(organization_id, mission_id)

  @doc "The spacecraft ids that have an active, enabled routing rule."
  @spec spacecraft_ids_with_usable_rule(binary(), binary()) :: [binary()]
  def spacecraft_ids_with_usable_rule(organization_id, mission_id),
    do: RoutingRuleStore.spacecraft_ids_with_usable_rule(organization_id, mission_id)

  @doc "How many active, enabled routing rules each of `spacecraft_ids` has: `%{id => count}`."
  @spec usable_rule_counts(binary(), binary(), [binary()]) :: %{binary() => pos_integer()}
  def usable_rule_counts(organization_id, mission_id, spacecraft_ids),
    do: RoutingRuleStore.usable_rule_counts(organization_id, mission_id, spacecraft_ids)

  @doc "The listen endpoint a transport configuration claims, or nil."
  @spec listen_endpoint(term()) :: ListenClaims.endpoint() | nil
  def listen_endpoint(configuration), do: ListenClaims.endpoint(configuration)

  @doc "Whether a mission's pinned provider bindings may listen on their endpoints."
  @spec check_listen_paths(binary(), [map()]) :: :ok | {:error, ListenClaims.reason()}
  def check_listen_paths(mission_id, paths), do: ListenClaims.check_paths(mission_id, paths)

  @doc "Targets annotated with the endpoint behind their primary uplink route."
  @spec annotate_uplink(binary(), binary(), [map()]) :: [map()]
  def annotate_uplink(organization_id, mission_id, targets),
    do: UplinkResolution.annotate(organization_id, mission_id, targets)

  @doc "A transport document with its derived fields, or the field errors."
  @spec derive_transports(binary(), binary(), map()) ::
          {:ok, Transports.derived()} | {:error, [Transports.field_error()]}
  def derive_transports(organization_id, mission_id, document),
    do: Transports.derive(organization_id, mission_id, document)

  @doc "Explicit, audited change from mTLS to a pinned plaintext delivery profile."
  def downgrade_delivery_auth(scope, mission_id, provider_id, binding_id, params),
    do: Transports.downgrade_delivery_auth(scope, mission_id, provider_id, binding_id, params)

  @doc "The registered transport kind definitions."
  @spec transport_kind_definitions() :: [TransportKind.entry()]
  def transport_kind_definitions, do: TransportKind.all()

  @doc "Where an effective profile's framing differs from its feeding transport."
  @spec framing_drift(String.t(), String.t(), [String.t()] | :all) :: [FramingDrift.item()]
  def framing_drift(organization_id, mission_id, only \\ :all),
    do: FramingDrift.audit(organization_id, mission_id, only)

  @doc "The spacecraft-route change-set documents of `ids`."
  def load_spacecraft_routes(organization_id, mission_id, ids),
    do: SpacecraftRoute.load(organization_id, mission_id, ids)
end
