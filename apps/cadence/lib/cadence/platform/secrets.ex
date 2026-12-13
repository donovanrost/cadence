defmodule Cadence.Platform.Secrets do
  @moduledoc """
  Ephemeral secret material for credentials: resolving a registered reference through the
  configured backend, creating, rotating and revoking it, and the options and name rules that
  decide which backends an environment allows.

  Other layers call these functions and hold `Contracts.ResolvedSecret`; the backends, the
  resolver and its configuration are this feature's internals.
  """

  alias Cadence.Platform.Secrets.{
    EnvBackend,
    ExternalBackend,
    MaterialPolicy,
    ProviderDeliveryListenerIdentity,
    Resolver,
    ResolverConfiguration
  }

  alias Cadence.Platform.Secrets.Contracts.ResolvedSecret

  @doc "Resolves a credential descriptor through the configured backend."
  @spec resolve(struct() | map(), keyword()) :: {:ok, ResolvedSecret.t()} | {:error, term()}
  def resolve(descriptor, opts \\ []), do: Resolver.resolve(descriptor, opts)

  @doc "Creates, rotates or revokes secret material through the configured backend."
  @spec mutate(:create | :rotate | :revoke, struct() | map(), keyword()) ::
          {:ok, ResolvedSecret.t()} | {:error, term()}
  def mutate(operation, descriptor, opts), do: Resolver.mutate(operation, descriptor, opts)

  @doc "Whether a secret backend is configured in `opts`."
  @spec configured?(keyword()) :: boolean()
  def configured?(opts \\ []), do: Resolver.configured?(opts)

  @doc "The module of a credential's backend type (`:env` or `:external`)."
  @spec backend_module(:env | :external) :: module()
  def backend_module(:env), do: EnvBackend
  def backend_module(:external), do: ExternalBackend

  @doc "Resolver options for provider credentials, from `opts` and the application configuration."
  @spec provider_options(keyword()) :: keyword()
  def provider_options(opts \\ []), do: ResolverConfiguration.provider_options(opts)

  @doc "Resolver options for data source credentials, from `opts` and the application configuration."
  @spec data_source_options(keyword()) :: keyword()
  def data_source_options(opts \\ []), do: ResolverConfiguration.data_source_options(opts)

  @doc "Whether data source credentials can be resolved with `opts`."
  @spec data_source_configured?(keyword()) :: boolean()
  def data_source_configured?(opts), do: ResolverConfiguration.data_source_configured?(opts)

  @doc "The keys a dashboard data source's secret material may hold."
  @spec dashboard_material_keys() :: [atom()]
  def dashboard_material_keys, do: MaterialPolicy.dashboard_keys()

  @doc "Resolves a descriptor through the local environment backend."
  @spec env_resolve(struct() | map(), keyword()) :: {:ok, map()} | {:error, term()}
  def env_resolve(descriptor, opts \\ []), do: EnvBackend.resolve(descriptor, opts)

  @doc "The variable prefix an organization's own credentials use: `CADENCE_TENANT_<ORG>_`."
  @spec env_tenant_prefix(binary()) :: binary()
  def env_tenant_prefix(organization_id), do: EnvBackend.tenant_prefix(organization_id)

  @doc "Whether an environment variable name may be read for the organization."
  @spec env_name_allowed?(term(), binary() | nil, keyword()) :: boolean()
  def env_name_allowed?(env_var, organization_id, opts \\ []),
    do: EnvBackend.allowed_name?(env_var, organization_id, opts)

  @doc "Whether an environment profile or credentials key may be used by the organization."
  @spec env_profile_allowed?(term(), binary() | nil, keyword()) :: boolean()
  def env_profile_allowed?(key, organization_id, opts \\ []),
    do: EnvBackend.profile_allowed?(key, organization_id, opts)

  @doc "Whether the provider delivery listener's TLS identity is configured and resolvable."
  @spec delivery_listener_configured?() :: boolean()
  def delivery_listener_configured?, do: ProviderDeliveryListenerIdentity.configured?()

  @doc "The listener's TLS socket options, or why its identity is unavailable."
  @spec delivery_listener_socket_options() :: {:ok, keyword()} | {:error, term()}
  def delivery_listener_socket_options, do: ProviderDeliveryListenerIdentity.socket_options()
end
