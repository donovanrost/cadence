defmodule Cadence.Fleet.ApplicationViews.Contracts.StatusProvider do
  @moduledoc """
  Read-side contract for a registered application status projection, by the `status_query_id` of the
  application definition that declares it.

  Inversion (DEC-SP-4): config :cadence_fleet, :application_status_providers
  """

  alias Cadence.Fleet.Applications.Contracts.ConsoleContext
  alias Cadence.Fleet.AppStatus.Contracts.Status
  alias Cadence.Platform.Auth.Contracts.Scope

  @callback load(Scope.t(), ConsoleContext.t()) :: {:ok, Status.t()} | {:error, term()}

  @doc "Invokes an already-admitted provider and contains malformed data or provider failure."
  def invoke(provider, scope, context) do
    case provider.load(scope, context) do
      {:ok, status} ->
        if Status.valid?(status), do: {:ok, status}, else: {:error, :invalid_application_status}

      _ ->
        {:error, :application_status_unavailable}
    end
  rescue
    _ -> {:error, :application_status_unavailable}
  catch
    _, _ -> {:error, :application_status_unavailable}
  end
end
