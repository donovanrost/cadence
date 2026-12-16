defmodule Cadence.MissionRuntime.ProviderAdapters do
  @moduledoc """
  Runtime lookup and dispatch facade for path-local provider adapters.
  """

  alias Cadence.Boundary.Modules
  alias Cadence.MissionRuntime.ActionRequests.ProviderRequest
  alias Cadence.MissionRuntime.ProcessNamespace

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorizationApplied,
    ListenerAuthorizationStatus,
    ListenerBinding,
    UpdateListenerAuthorization
  }

  alias Cadence.MissionRuntime.Engine.Cluster
  alias Cadence.MissionRuntime.ProviderAdapters.InboundSocket.Authorization
  alias Cadence.MissionRuntime.ProviderAdapters.Registry, as: ProviderRegistry
  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket

  @doc "The keys of the first-party provider adapters."
  @spec adapter_keys() :: [atom()]
  def adapter_keys, do: Map.keys(ProviderRegistry.default())

  @doc """
  Whether a listen-mode binding on a path of `direction` binds its own socket (a fixed port),
  as opposed to sharing the mission's profile acceptor.
  """
  @spec own_listener?(atom(), map(), :uplink | :downlink) :: boolean()
  def own_listener?(:tcp_socket, configuration, direction),
    do: TCPSocket.own_listener?(configuration, direction)

  def own_listener?(_adapter_key, _configuration, _direction), do: false

  @spec deliver_uplink(binary(), binary(), binary(), ProviderRequest.t()) ::
          {:ok, map()} | {:error, term()}
  def deliver_uplink(
        mission_id,
        realized_contact_id,
        path_id,
        %ProviderRequest{} = provider_request
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) do
    deliver_uplink(
      ProcessNamespace.default(),
      mission_id,
      realized_contact_id,
      path_id,
      provider_request
    )
  end

  @spec deliver_uplink(
          ProcessNamespace.t(),
          binary(),
          binary(),
          binary(),
          ProviderRequest.t()
        ) :: {:ok, map()} | {:error, term()}
  def deliver_uplink(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        %ProviderRequest{} = provider_request
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) do
    with {:ok, adapter_module} <-
           ProviderRegistry.fetch_module(provider_request.provider_adapter_key),
         {:ok, provider_runtime} <-
           provider_runtime(
             process_namespace,
             mission_id,
             realized_contact_id,
             path_id,
             provider_request.provider_binding_id
           ) do
      adapter_module.deliver_uplink(provider_runtime, provider_request)
    end
  end

  @doc "Returns a provider connection incarnation; it conveys no send authority."
  def uplink_session(namespace, mission, contact, path, binding, adapter_key) do
    with {:ok, adapter} <- ProviderRegistry.fetch_module(adapter_key),
         {:ok, runtime} <- provider_runtime(namespace, mission, contact, path, binding) do
      adapter.uplink_session(runtime)
    end
  end

  @doc "Drops an unverified peer's connection on the path's provider runtime (DECISIONS #67)."
  @spec drop_unverified_peer(
          ProcessNamespace.t(),
          binary(),
          binary(),
          binary(),
          binary(),
          atom(),
          binary(),
          term()
        ) :: :ok | {:error, term()}
  def drop_unverified_peer(namespace, mission, contact, path, binding, adapter_key, peer, reason) do
    with {:ok, adapter} <- ProviderRegistry.fetch_module(adapter_key),
         true <-
           Modules.exports?(adapter, :drop_unverified_peer, 3) ||
             {:error, :unsupported_by_adapter},
         {:ok, runtime} <- provider_runtime(namespace, mission, contact, path, binding) do
      adapter.drop_unverified_peer(runtime, peer, reason)
    end
  end

  @spec snapshot(binary(), binary(), binary(), binary(), atom()) ::
          {:ok, map()} | {:error, term()}
  def snapshot(mission_id, realized_contact_id, path_id, provider_binding_id, adapter_key)
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(provider_binding_id) and is_atom(adapter_key) do
    snapshot(
      ProcessNamespace.default(),
      mission_id,
      realized_contact_id,
      path_id,
      provider_binding_id,
      adapter_key
    )
  end

  @spec snapshot(ProcessNamespace.t(), binary(), binary(), binary(), binary(), atom()) ::
          {:ok, map()} | {:error, term()}
  def snapshot(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        provider_binding_id,
        adapter_key
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(provider_binding_id) and is_atom(adapter_key) do
    with {:ok, adapter_module} <- ProviderRegistry.fetch_module(adapter_key),
         {:ok, provider_runtime} <-
           provider_runtime(
             process_namespace,
             mission_id,
             realized_contact_id,
             path_id,
             provider_binding_id
           ) do
      adapter_module.snapshot(provider_runtime)
    end
  end

  @spec quiesce(binary(), binary(), binary(), binary(), atom()) ::
          {:ok, map()} | {:error, term()}
  def quiesce(mission_id, realized_contact_id, path_id, provider_binding_id, adapter_key)
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(provider_binding_id) and is_atom(adapter_key) do
    quiesce(
      ProcessNamespace.default(),
      mission_id,
      realized_contact_id,
      path_id,
      provider_binding_id,
      adapter_key
    )
  end

  @spec quiesce(ProcessNamespace.t(), binary(), binary(), binary(), binary(), atom()) ::
          {:ok, map()} | {:error, term()}
  def quiesce(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        provider_binding_id,
        adapter_key
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(provider_binding_id) and is_atom(adapter_key) do
    with {:ok, adapter_module} <- ProviderRegistry.fetch_module(adapter_key),
         {:ok, provider_runtime} <-
           provider_runtime(
             process_namespace,
             mission_id,
             realized_contact_id,
             path_id,
             provider_binding_id
           ) do
      adapter_module.quiesce(provider_runtime)
    end
  end

  @doc """
  Applies a control-issued listener authorization to the running adapter the request addresses
  (same addressing as `snapshot/5` and `quiesce/5`).
  """
  @spec update_listener_authorization(
          binary(),
          binary(),
          binary(),
          binary(),
          atom(),
          UpdateListenerAuthorization.t()
        ) :: {:ok, ListenerAuthorizationApplied.t()} | {:error, term()}
  def update_listener_authorization(
        mission_id,
        realized_contact_id,
        path_id,
        provider_binding_id,
        adapter_key,
        %UpdateListenerAuthorization{} = request
      ),
      do:
        update_listener_authorization(
          ProcessNamespace.default(),
          mission_id,
          realized_contact_id,
          path_id,
          provider_binding_id,
          adapter_key,
          request
        )

  @spec update_listener_authorization(
          ProcessNamespace.t(),
          binary(),
          binary(),
          binary(),
          binary(),
          atom(),
          UpdateListenerAuthorization.t()
        ) :: {:ok, ListenerAuthorizationApplied.t()} | {:error, term()}
  def update_listener_authorization(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        provider_binding_id,
        adapter_key,
        %UpdateListenerAuthorization{} = request
      ) do
    with {:ok, adapter_module} <- ProviderRegistry.fetch_module(adapter_key),
         true <-
           Modules.exports?(adapter_module, :update_listener_authorization, 2) ||
             {:error, :unsupported_by_adapter},
         {:ok, provider_runtime} <-
           provider_runtime(
             process_namespace,
             mission_id,
             realized_contact_id,
             path_id,
             provider_binding_id
           ) do
      adapter_module.update_listener_authorization(provider_runtime, request)
    end
  catch
    :exit, _gone -> {:error, :adapter_not_running}
  end

  @doc """
  The authorization every running listener adapter of the mission holds: the "applied" half of
  control's reconcile. Starts nothing; an adapter that has gone is left out.
  """
  @spec listener_authorizations(binary()) :: [ListenerAuthorizationStatus.t()]
  def listener_authorizations(mission_id) when is_binary(mission_id),
    do: listener_authorizations(ProcessNamespace.default(), mission_id)

  @spec listener_authorizations(ProcessNamespace.t(), binary()) ::
          [ListenerAuthorizationStatus.t()]
  def listener_authorizations(%ProcessNamespace{} = process_namespace, mission_id)
      when is_binary(mission_id) do
    process_namespace
    |> Cluster.select([{{{:provider_runtime, mission_id, :_, :_, :_}, :"$1", :_}, [], [:"$1"]}])
    |> Enum.flat_map(&listener_status/1)
  end

  defp listener_status(adapter) do
    case TCPSocket.listener_authorization_status(adapter) do
      {:ok, %ListenerAuthorizationStatus{} = status} -> [status]
      :none -> []
    end
  catch
    :exit, _gone -> []
  end

  @doc """
  The listener binding a provider binding's spec describes, or `:none` when the binding is not a
  provider-managed listener. Control reads it from a contact's spec to ask management the right
  question; the adapter and the answer use the same identity.
  """
  @spec listener_binding(atom(), binary() | nil, binary(), map(), map()) ::
          {:ok, ListenerBinding.t()} | :none
  def listener_binding(:tcp_socket, organization_id, mission_id, configuration, metadata) do
    case TCPSocket.Configuration.normalize(configuration) do
      %{mode: :listen, delivery_auth: mode} = config when mode in [:plaintext, :mtls] ->
        Authorization.binding(mode, organization_id, mission_id, metadata, config)

      _not_a_listener ->
        :none
    end
  rescue
    # A configuration the adapter cannot normalize fails at the adapter's own start.
    _invalid -> :none
  end

  def listener_binding(_adapter_key, _organization_id, _mission_id, _configuration, _metadata),
    do: :none

  defp provider_runtime(
         process_namespace,
         mission_id,
         realized_contact_id,
         path_id,
         provider_binding_id
       ) do
    case Elixir.Registry.lookup(
           process_namespace.registry,
           {:provider_runtime, mission_id, realized_contact_id, path_id, provider_binding_id}
         ) do
      [{provider_runtime, _value}] -> {:ok, provider_runtime}
      [] -> {:error, {:provider_runtime_not_running, provider_binding_id}}
    end
  end
end
