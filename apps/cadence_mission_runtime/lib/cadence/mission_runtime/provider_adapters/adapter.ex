defmodule Cadence.MissionRuntime.ProviderAdapters.Adapter do
  @moduledoc """
  ABI for one path-local provider adapter runtime.
  """

  alias Cadence.MissionRuntime.ActionRequests.ProviderRequest

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerAuthorizationApplied,
    UpdateListenerAuthorization
  }

  @callback child_spec(keyword()) :: Supervisor.child_spec()
  @callback uplink_session(pid()) :: {:ok, map()} | {:error, term()}
  @callback snapshot(pid()) :: {:ok, map()} | {:error, term()}
  @callback quiesce(pid()) :: {:ok, map()} | {:error, term()}
  @callback deliver_uplink(pid(), ProviderRequest.t()) :: {:ok, map()} | {:error, term()}

  @doc """
  Drops the connection to `peer` because qualification couldn't verify it, and keeps
  accepting (DECISIONS #67). `{:error, :peer_not_connected}` when `peer` isn't the current one.
  """
  @callback drop_unverified_peer(pid(), binary(), term()) :: :ok | {:error, term()}

  @doc """
  Applies a control-issued `ListenerAuthorization` to a listening adapter (the adapter is a
  receiver of the command; it never reads the configuration itself).
  """
  @callback update_listener_authorization(pid(), UpdateListenerAuthorization.t()) ::
              {:ok, ListenerAuthorizationApplied.t()} | {:error, term()}

  @optional_callbacks drop_unverified_peer: 3, update_listener_authorization: 2
end
