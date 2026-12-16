defmodule Cadence.MissionRuntime.ProviderAdapters.InboundSocket.Authorization do
  @moduledoc """
  A listener owner's in-memory authorization for one delivery binding.

  The policy applies only what it is given: control pushes a leased `ListenerAuthorization`
  (in the contact's runtime spec at start, then by `install/2`), and data never reads management
  configuration. Both certificate checks (the handshake and the stream check) use the installed
  index, with no database access.

  ## What `install/2` guarantees

    1. An authorization for another binding or credential is rejected and changes nothing.
    2. One issued before the held one is ignored, except that a leaf it revokes stays revoked.
    3. The same content as the held one renews the lease (it restarts at receipt).
    4. **Revocation is sticky.** A fingerprint revoked in any authorization the adapter has seen
       stays refused for the life of the adapter, so a late or reordered push can never re-grant
       it. Management never un-revokes a generation; a reissue is a new fingerprint.
    5. Otherwise the new index replaces the old in one write.

  ## Fail closed

  The index is trusted for `lease_ms` after receipt (monotonic clock). After that every check
  answers `{:error, :stale_index}` until control renews it.
  """

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorization,
    ListenerAuthorizationApplied,
    ListenerAuthorizationStatus,
    ListenerBinding,
    ListenerLeaf,
    UpdateListenerAuthorization
  }

  defstruct [
    :table,
    :mode,
    :organization_id,
    :mission_id,
    :provider_id,
    :binding_id,
    :ref,
    :host,
    :port
  ]

  @type t :: %__MODULE__{}

  @doc """
  The binding a provider-managed listener holds, or `:none` for one that is not provider-managed
  (it needs no policy).
  """
  @spec binding(:plaintext | :mtls, binary() | nil, binary(), map(), map()) ::
          {:ok, ListenerBinding.t()} | :none
  def binding(mode, org, mission, metadata, config) do
    provider = metadata["mission_provider_id"]
    binding = metadata["materialized_from_transport_id"]

    if is_binary(org) and is_binary(provider) and is_binary(binding) and
         metadata["transport_origin"] == "provider_managed" do
      {:ok,
       %ListenerBinding{
         organization_id: org,
         mission_id: mission,
         provider_id: provider,
         delivery_binding_id: binding,
         credential_ref: config.delivery_credential_ref,
         host: config.host,
         port: config.port,
         mode: mode
       }}
    else
      :none
    end
  end

  @doc """
  Starts the policy for a listener. `initial` is the authorization the contact's runtime spec
  carried for this binding.

  A listener that is not a provider-managed binding runs plaintext with no policy (`{:ok, nil}`)
  and refuses mTLS (`{:error, :wrong_binding}`). A managed binding without an authorization, or
  with one whose verdict is ineligible, fails closed. An initial authorization whose lease has
  already lapsed on the wall clock (an adapter restart re-runs its start options) is not
  installed: the listener waits for control's next push and refuses meanwhile.
  """
  @spec start(:plaintext | :mtls, binary() | nil, binary(), map(), map(), term()) ::
          {:ok, t() | nil} | {:error, term()}
  def start(mode, org, mission, metadata, config, initial) do
    case binding(mode, org, mission, metadata, config) do
      {:ok, binding} -> start_managed(binding, config, initial)
      :none -> if mode == :plaintext, do: {:ok, nil}, else: {:error, :wrong_binding}
    end
  end

  defp start_managed(binding, config, %ListenerAuthorization{} = initial) do
    policy = %__MODULE__{
      table: :ets.new(__MODULE__, [:protected, read_concurrency: true]),
      mode: binding.mode,
      organization_id: binding.organization_id,
      mission_id: binding.mission_id,
      provider_id: binding.provider_id,
      binding_id: binding.delivery_binding_id,
      ref: binding.credential_ref,
      host: config.host,
      port: config.port
    }

    cond do
      lapsed?(initial) -> {:ok, policy}
      put(policy, initial) == :rejected_mismatch -> {:error, :wrong_binding}
      true -> with :ok <- listener_ready(policy), do: {:ok, policy}
    end
  end

  defp start_managed(_binding, _config, _missing), do: {:error, :wrong_binding}

  defp lapsed?(%ListenerAuthorization{issued_at: issued_at, lease_ms: lease_ms}),
    do: DateTime.diff(DateTime.utc_now(), issued_at, :millisecond) >= lease_ms

  @doc """
  Applies a pushed authorization to the policy; see the moduledoc for the rules. Only the owner
  of the table (the adapter process) may call it.
  """
  @spec install(t(), UpdateListenerAuthorization.t()) :: {:ok, ListenerAuthorizationApplied.t()}
  def install(
        %__MODULE__{} = policy,
        %UpdateListenerAuthorization{authorization: %ListenerAuthorization{} = authorization} =
          request
      ) do
    {:ok,
     %ListenerAuthorizationApplied{
       request_id: request.request_id,
       content_sha256: authorization.content_sha256,
       issued_at: authorization.issued_at,
       applied_at: DateTime.utc_now(),
       effect: put(policy, authorization),
       listener: :open
     }}
  end

  defp put(policy, authorization) do
    cond do
      not matches?(policy, authorization) ->
        :rejected_mismatch

      older?(policy, authorization) ->
        remember_revocations(policy, authorization)
        :ignored_older

      true ->
        effect = if renewal?(policy, authorization), do: :renewed, else: :installed
        remember_revocations(policy, authorization)

        :ets.insert(policy.table, [
          {:held, authorization.content_sha256, authorization.issued_at},
          {:snapshot, System.monotonic_time(:millisecond), authorization.lease_ms,
           result(authorization)}
        ])

        effect
    end
  end

  defp matches?(policy, authorization) do
    authorization.organization_id == policy.organization_id and
      authorization.mission_id == policy.mission_id and
      authorization.delivery_binding_id == policy.binding_id and
      authorization.credential_ref == policy.ref
  end

  defp older?(policy, authorization) do
    case :ets.lookup(policy.table, :held) do
      [{:held, _sha, held_at}] -> DateTime.compare(authorization.issued_at, held_at) == :lt
      [] -> false
    end
  end

  defp renewal?(policy, authorization) do
    case :ets.lookup(policy.table, :held) do
      [{:held, sha, _held_at}] -> sha == authorization.content_sha256
      [] -> false
    end
  end

  defp remember_revocations(policy, authorization) do
    revoked =
      for {fingerprint, %ListenerLeaf{state: :revoked}} <- authorization.leaves,
          do: {{:revoked, fingerprint}, true}

    :ets.insert(policy.table, revoked)
  end

  defp result(%ListenerAuthorization{verdict: :eligible, leaves: leaves}), do: {:ok, leaves}
  defp result(%ListenerAuthorization{verdict: {:ineligible, reason}}), do: {:error, reason}

  @doc "What the policy holds, for control's reconcile. `identity` names the adapter's path."
  @spec status(t(), map()) :: ListenerAuthorizationStatus.t()
  def status(%__MODULE__{} = policy, identity) do
    %ListenerAuthorizationStatus{
      realized_contact_id: identity.realized_contact_id,
      path_id: identity.path_id,
      provider_binding_id: identity.provider_binding_id,
      adapter_key: :tcp_socket,
      binding: %ListenerBinding{
        organization_id: policy.organization_id,
        mission_id: policy.mission_id,
        provider_id: policy.provider_id,
        delivery_binding_id: policy.binding_id,
        credential_ref: policy.ref,
        host: policy.host,
        port: policy.port,
        mode: policy.mode
      },
      held: held(policy)
    }
  end

  defp held(policy) do
    with [{:held, sha, issued_at}] <- :ets.lookup(policy.table, :held),
         [{:snapshot, at, lease_ms, _result}] <- :ets.lookup(policy.table, :snapshot) do
      remaining = lease_ms - (System.monotonic_time(:millisecond) - at)
      %{content_sha256: sha, issued_at: issued_at, lease_remaining_ms: max(remaining, 0)}
    else
      _none -> nil
    end
  end

  def listener_ready(nil), do: :ok

  def listener_ready(%__MODULE__{} = policy) do
    with {:ok, _leaves} <- snapshot(policy), do: :ok
  end

  def authorize(%__MODULE__{mode: :mtls} = policy, fingerprint) do
    with {:ok, leaves} <- snapshot(policy),
         :ok <- check_not_revoked(policy, fingerprint),
         {:ok, leaf} <- fetch_leaf(leaves, fingerprint),
         :ok <- check_generation(leaf) do
      {:ok,
       %{
         "provider_binding_id" => policy.binding_id,
         "client_certificate_fingerprint" => fingerprint,
         "client_certificate_generation" => leaf.generation
       }}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def authorize(_policy, _fingerprint), do: {:error, :wrong_binding}

  def stream_allowed?(nil, nil), do: :ok

  def stream_allowed?(%__MODULE__{mode: :plaintext} = policy, nil), do: listener_ready(policy)

  def stream_allowed?(policy, %{"client_certificate_fingerprint" => fingerprint} = identity) do
    case authorize(policy, fingerprint) do
      {:ok, ^identity} -> :ok
      {:ok, _other} -> {:error, :wrong_binding}
      {:error, _reason} = error -> error
    end
  end

  def stream_allowed?(_policy, _identity), do: {:error, :mode_mismatch}

  defp check_not_revoked(policy, fingerprint) do
    case :ets.lookup(policy.table, {:revoked, fingerprint}) do
      [] -> :ok
      _revoked -> {:error, :revoked}
    end
  rescue
    ArgumentError -> {:error, :stale_index}
  end

  defp check_generation(%ListenerLeaf{state: :revoked}), do: {:error, :revoked}

  defp check_generation(%ListenerLeaf{valid_until: %DateTime{} = valid_until}) do
    if DateTime.after?(valid_until, DateTime.utc_now()), do: :ok, else: {:error, :expired}
  end

  defp check_generation(%ListenerLeaf{}), do: {:error, :expired}

  defp fetch_leaf(leaves, fingerprint) do
    case Map.fetch(leaves, fingerprint) do
      {:ok, _leaf} = result -> result
      :error -> {:error, :unknown_leaf}
    end
  end

  defp snapshot(policy) do
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(policy.table, :snapshot) do
      [{:snapshot, at, lease_ms, result}] when now - at < lease_ms -> result
      _stale -> {:error, :stale_index}
    end
  rescue
    ArgumentError -> {:error, :stale_index}
  end
end
