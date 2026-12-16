defmodule Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerAuthorization do
  @moduledoc """
  The exact, leased authorization basis of one listening delivery binding.

  Control derives it from management's credential and transport rows and hands it to the adapter
  (in the contact's runtime spec at start, then by `Cadence.MissionRuntime.ProviderAdapters.update_listener_authorization/6`).
  Data applies only what it is given and never reads management configuration.

  Immutable and identified: `content_sha256` covers the binding, verdict and leaves (not
  `issued_at` or `lease_ms`), so an unchanged basis renews the lease without a new identity.
  `issued_at` is control's clock and orders pushes: an older one is ignored.

  ## Fail-closed lease

  An adapter accepts the authorization for `lease_ms` after it received it (monotonic clock).
  When the lease lapses without a renewal the adapter refuses every handshake and drops a
  connected peer (`:stale_index`). Control renews every 30 s against a 60 s lease, so a control
  outage longer than the lease drops live listener peers. This is deliberate and matches the
  database outage behaviour it replaced (DEC-ORCH-13.2): a credential check never fails open.

  ## Verdict

    * `:eligible` carries the leaves. A plaintext listener has an empty `leaves` map.
    * `{:ineligible, :wrong_binding}` the binding is not (or no longer) an active provider-managed
      listener with this credential, host and port.
    * `{:ineligible, :mode_mismatch}` the transport now asks for the other delivery mode.
  """

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.ListenerLeaf
  alias Cadence.Platform.ContentHash

  @type verdict :: :eligible | {:ineligible, :wrong_binding | :mode_mismatch}

  @type t :: %__MODULE__{
          organization_id: binary(),
          mission_id: binary(),
          delivery_binding_id: binary(),
          credential_ref: binary() | nil,
          issued_at: DateTime.t(),
          lease_ms: pos_integer(),
          verdict: verdict(),
          leaves: %{optional(binary()) => ListenerLeaf.t()},
          content_sha256: binary()
        }

  @enforce_keys [
    :organization_id,
    :mission_id,
    :delivery_binding_id,
    :credential_ref,
    :issued_at,
    :lease_ms,
    :verdict,
    :leaves,
    :content_sha256
  ]
  defstruct @enforce_keys

  @doc "Builds an authorization and computes its content hash."
  @spec new(map()) :: {:ok, t()} | {:error, {:invalid_listener_authorization, atom()}}
  def new(attrs) when is_map(attrs) do
    leaves = Map.get(attrs, :leaves, %{})
    verdict = Map.get(attrs, :verdict)

    with :ok <- binary(Map.get(attrs, :organization_id), :organization_id),
         :ok <- binary(Map.get(attrs, :mission_id), :mission_id),
         :ok <- binary(Map.get(attrs, :delivery_binding_id), :delivery_binding_id),
         :ok <- optional_binary(Map.get(attrs, :credential_ref), :credential_ref),
         :ok <- issued_at(Map.get(attrs, :issued_at)),
         :ok <- lease(Map.get(attrs, :lease_ms)),
         :ok <- verdict(verdict, leaves),
         :ok <- leaves(leaves) do
      authorization = %__MODULE__{
        organization_id: attrs.organization_id,
        mission_id: attrs.mission_id,
        delivery_binding_id: attrs.delivery_binding_id,
        credential_ref: attrs.credential_ref,
        issued_at: attrs.issued_at,
        lease_ms: attrs.lease_ms,
        verdict: verdict,
        leaves: leaves,
        content_sha256: ""
      }

      {:ok, %{authorization | content_sha256: content_sha256(authorization)}}
    end
  end

  @doc "The hash of the binding keys, verdict and leaves."
  @spec content_sha256(t()) :: binary()
  def content_sha256(%__MODULE__{} = authorization) do
    ContentHash.term_sha256(%{
      organization_id: authorization.organization_id,
      mission_id: authorization.mission_id,
      delivery_binding_id: authorization.delivery_binding_id,
      credential_ref: authorization.credential_ref,
      verdict: authorization.verdict,
      leaves: authorization.leaves
    })
  end

  defp binary(value, _field) when is_binary(value) and value != "", do: :ok
  defp binary(_value, field), do: invalid(field)

  defp optional_binary(nil, _field), do: :ok
  defp optional_binary(value, field), do: binary(value, field)

  defp issued_at(%DateTime{}), do: :ok
  defp issued_at(_value), do: invalid(:issued_at)

  defp lease(value) when is_integer(value) and value > 0, do: :ok
  defp lease(_value), do: invalid(:lease_ms)

  defp verdict(:eligible, _leaves), do: :ok

  defp verdict({:ineligible, reason}, leaves)
       when reason in [:wrong_binding, :mode_mismatch] and leaves == %{},
       do: :ok

  defp verdict(_verdict, _leaves), do: invalid(:verdict)

  defp leaves(leaves) when is_map(leaves) do
    if Enum.all?(leaves, fn
         {fingerprint, %ListenerLeaf{fingerprint: fingerprint, state: state}} ->
           is_binary(fingerprint) and state in [:live, :revoked]

         _other ->
           false
       end),
       do: :ok,
       else: invalid(:leaves)
  end

  defp leaves(_leaves), do: invalid(:leaves)

  defp invalid(field), do: {:error, {:invalid_listener_authorization, field}}
end
