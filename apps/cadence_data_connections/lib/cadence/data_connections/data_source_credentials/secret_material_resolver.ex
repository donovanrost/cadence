defmodule Cadence.DataConnections.DataSourceCredentials.SecretMaterialResolver do
  @moduledoc "Compatibility resolver backed by the shared secret subsystem."

  alias Cadence.Flight.DataSources.ResolvedSourceCredential
  alias Cadence.Platform.Secrets

  @spec resolve(ResolvedSourceCredential.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def resolve(%ResolvedSourceCredential{} = credential, opts \\ []) when is_list(opts) do
    opts =
      opts
      |> Secrets.data_source_options()
      |> Keyword.put(:secret_backend, secret_backend(opts))
      |> Keyword.put(:allowed_material_keys, Secrets.dashboard_material_keys())
      |> Keyword.put(:sanitize_secret_errors?, false)

    case Secrets.resolve(credential, opts) do
      {:ok, resolved} ->
        {:ok, resolved.material}

      {:error, :secret_backend_not_configured} ->
        {:error, :credential_secret_backend_not_configured}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec configured?(keyword()) :: boolean()
  def configured?(opts \\ []), do: Secrets.data_source_configured?(opts)

  @spec secret_backend(keyword()) :: term()
  def secret_backend(opts) do
    opts = Secrets.data_source_options(opts)
    Keyword.get(opts, :credential_secret_backend) || Keyword.get(opts, :secret_backend)
  end
end
