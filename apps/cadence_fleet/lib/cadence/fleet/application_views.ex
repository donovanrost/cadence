defmodule Cadence.Fleet.ApplicationViews do
  @moduledoc "Host-standard read boundary for registered application status projections."

  alias Cadence.Fleet.Applications, as: ManagedApplications

  alias Cadence.Fleet.Applications.Contracts.{
    ApplicationDefinition,
    ApplicationInstallation,
    ConsoleContext
  }

  alias Cadence.Fleet.AppStatus.Contracts.Status

  alias Cadence.Fleet.ApplicationViews.Contracts.StatusProvider
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy

  # The status providers the areas register, `query_id => module`
  # (`config :cadence_fleet, :application_status_providers`).
  defp providers, do: Application.get_env(:cadence_fleet, :application_status_providers, %{})

  @spec validate_providers() ::
          :ok | {:error, :invalid_application_status_provider_registry}
  def validate_providers,
    do: validate_providers(ManagedApplications.all_applications(), providers())

  @doc false
  @spec validate_providers([ApplicationDefinition.t()], map()) ::
          :ok | {:error, :invalid_application_status_provider_registry}
  def validate_providers(definitions, providers)
      when is_list(definitions) and is_map(providers) do
    required_query_ids =
      definitions
      |> Enum.map(& &1.status_query_id)
      |> Enum.reject(&is_nil/1)

    registered_query_ids = Map.keys(providers)

    if unique?(required_query_ids) and
         same_identities?(required_query_ids, registered_query_ids) and
         Enum.all?(providers, fn {_query_id, provider} ->
           Code.ensure_loaded?(provider) and function_exported?(provider, :load, 2)
         end) do
      :ok
    else
      {:error, :invalid_application_status_provider_registry}
    end
  end

  def validate_providers(_definitions, _providers),
    do: {:error, :invalid_application_status_provider_registry}

  @spec load_status(Scope.t(), ApplicationDefinition.t(), ConsoleContext.t()) ::
          {:ok, Status.t()} | {:error, term()}
  def load_status(
        %Scope{} = current_scope,
        %ApplicationDefinition{status_query_id: query_id} = requested_definition,
        %ConsoleContext{} = console_context
      )
      when is_binary(query_id) do
    with {:ok, definition} <-
           ManagedApplications.fetch_available(
             requested_definition.application_key,
             requested_definition.version
           ),
         true <- definition == requested_definition,
         :ok <- authorize_status(current_scope, console_context),
         {:ok, installation} <-
           ManagedApplications.fetch_installed(
             current_scope,
             console_context,
             definition.application_key
           ),
         :ok <- ensure_installation_version(installation, definition.version),
         {:ok, provider} <- fetch_provider(query_id) do
      StatusProvider.invoke(provider, current_scope, console_context)
    else
      false -> {:error, :undeclared_application_status_query}
      {:error, reason} -> {:error, reason}
    end
  end

  def load_status(
        %Scope{},
        %ApplicationDefinition{availability: :roadmap},
        %ConsoleContext{}
      ) do
    {:ok, Status.roadmap()}
  end

  def load_status(%Scope{}, %ApplicationDefinition{}, %ConsoleContext{}) do
    {:ok, Status.unavailable()}
  end

  defp fetch_provider(query_id) do
    case Map.fetch(providers(), query_id) do
      {:ok, provider} -> {:ok, provider}
      :error -> {:error, :unknown_application_status_query}
    end
  end

  defp authorize_status(current_scope, console_context) do
    Policy.authorize(current_scope, :operate_mission, %{
      organization_id: current_scope.organization_id,
      mission_id: console_context.mission_id
    })
  end

  defp ensure_installation_version(
         %ApplicationInstallation{application_version: version},
         version
       ),
       do: :ok

  defp ensure_installation_version(%ApplicationInstallation{}, _requested_version),
    do: {:error, :application_installation_version_mismatch}

  defp same_identities?(left, right),
    do: MapSet.equal?(MapSet.new(left), MapSet.new(right))

  defp unique?(identities), do: length(identities) == length(Enum.uniq(identities))
end
