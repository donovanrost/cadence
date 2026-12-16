defmodule Cadence.MissionRuntime.ProviderAdapters.TCPSocket.Configuration do
  @moduledoc """
  A TCP provider binding's configuration, as the adapter reads it (`normalize/1`): string or atom
  keys, the profile's listener choice (#87), its source allowlist (#990, DECISIONS #115) and its
  quiet-connection threshold (ux U50). Planning reads the listener rules from here too (#361).
  """

  alias Cadence.Flight.Comms.PeerAddresses

  # (ux U50) Default for quiet_connection_ms: our own connection read nothing for this long.
  @quiet_connection_ms 30_000
  @protocol_families ~w(space_packet packet space_packet_stream tm tm_transfer_frame cop1_clcw)a

  @doc """
  Whether a provider configuration asks for the profile's shared listener (#87: `listener:
  "shared"`). The runtime's own test (`normalize/1`); planning reads it too (#361).
  """
  @spec shared_listener_config?(map()) :: boolean()
  def shared_listener_config?(configuration) when is_map(configuration),
    do:
      Map.get(configuration, :listener, Map.get(configuration, "listener")) in [:shared, "shared"]

  def shared_listener_config?(_configuration), do: false

  @doc """
  Whether a listen-mode binding on a path of `direction` binds its OWN socket on its host:port,
  so a second contact on the same endpoint at the same time fails `eaddrinuse`
  (`listener_in_use`). Only a shared-listener downlink registers with the profile's acceptor
  instead (`start_socket_provider/3`); uplink always keeps its own listener. Planning's
  listener-overlap flag (#361, U58 (b)) uses this rule, not a copy of it.
  """
  @spec own_listener?(map(), :uplink | :downlink) :: boolean()
  def own_listener?(configuration, direction),
    do: not (direction == :downlink and shared_listener_config?(configuration))

  @doc "The adapter's view of a binding's configuration."
  @spec normalize(map()) :: map()
  def normalize(configuration) when is_map(configuration) do
    mode =
      case Map.get(configuration, :mode, Map.get(configuration, "mode", :connect)) do
        :connect -> :connect
        "connect" -> :connect
        :listen -> :listen
        "listen" -> :listen
      end

    peers =
      Map.get(configuration, :expected_peer_addresses, configuration["expected_peer_addresses"])

    %{
      mode: mode,
      delivery_auth: delivery_auth(configuration),
      delivery_credential_ref:
        Map.get(configuration, :delivery_credential_ref, configuration["delivery_credential_ref"]),
      host: Map.get(configuration, :host, Map.get(configuration, "host", "127.0.0.1")),
      port: Map.get(configuration, :port, Map.get(configuration, "port", 0)),
      ingress_protocol_family: ingress_protocol_family(configuration),
      fixed_message_bytes:
        Map.get(
          configuration,
          :fixed_message_bytes,
          Map.get(configuration, "fixed_message_bytes")
        ) ||
          Map.get(configuration, :frame_size, Map.get(configuration, "frame_size")),
      ingress_transport_binding_id:
        Map.get(
          configuration,
          :ingress_transport_binding_id,
          Map.get(configuration, "ingress_transport_binding_id")
        ),
      source_ref: Map.get(configuration, :source_ref, Map.get(configuration, "source_ref")),
      ingress_metadata:
        Map.get(configuration, :ingress_metadata, Map.get(configuration, "ingress_metadata", %{})),
      # (#87) A listen-mode downlink shares one listener per profile when the profile says
      # "listener" => "shared" (opt-in while profiles are moved over).
      shared_listener?: shared_listener_config?(configuration),
      # (#990, DECISIONS #115) The peers a listening endpoint accepts; a peer outside them is
      # refused before any frame is read.
      allowed_peers: PeerAddresses.ranges(if(is_list(peers), do: peers)),
      invalid_allowlist?: PeerAddresses.classify(peers) in [:invalid, :too_broad],
      # (ux U50) How long our own connection goes without reads before a second connection for
      # this contact counts as a refusal (refuse_second_connection/2).
      quiet_connection_ms:
        configuration
        |> Map.get(
          :quiet_connection_ms,
          Map.get(configuration, "quiet_connection_ms", @quiet_connection_ms)
        )
        |> coerce_integer()
        # A key present with null means the default (api-ops): never fail a contact start on it.
        |> Kernel.||(@quiet_connection_ms)
    }
  end

  defp ingress_protocol_family(configuration) do
    case Map.get(
           configuration,
           :ingress_protocol_family,
           configuration["ingress_protocol_family"]
         ) do
      family when is_atom(family) -> family
      family when is_binary(family) -> known_family(family) || String.to_existing_atom(family)
    end
  end

  # A persisted family is a string. The families the runtime decodes are literals here, so they
  # exist as atoms however little of the system is loaded (a test VM loads modules lazily).
  defp known_family(family),
    do: Enum.find(@protocol_families, &(Atom.to_string(&1) == family))

  defp delivery_auth(configuration) do
    case Map.get(configuration, :delivery_auth, configuration["delivery_auth"]) do
      value when value in [nil, :plaintext, "plaintext"] -> :plaintext
      value when value in [:mtls, "mtls"] -> :mtls
      _invalid -> :unsupported
    end
  end

  defp coerce_integer(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {integer, ""} -> integer
      _not_an_integer -> value
    end
  end

  defp coerce_integer(value), do: value
end
