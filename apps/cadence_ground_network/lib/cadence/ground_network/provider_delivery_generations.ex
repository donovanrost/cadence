defmodule Cadence.GroundNetwork.ProviderDeliveryGenerations do
  @moduledoc """
  The certificate generations a delivery listener may judge for a binding's credential, in one
  statement: the binding's credential row, only while its mission provider, provider-account
  grant and provider account are all active, with each certificate generation that is current,
  previous or not yet expired (a revoked one is kept so a listener can say so). A binding that is
  retired, unknown or whose provider, grant or account is no longer active is
  `{:error, :delivery_binding_unavailable}`.

  The statement joins the tables of four features of the area, so it is a read feature (which may
  read any table) and keeps the cost of a check to one round trip. `ProviderDeliveryCredentials`
  reaches it through the documented port `Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.Generations`
  (config `:cadence_ground_network, :provider_delivery_generations`).
  """

  @behaviour Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.Generations

  alias Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.CredentialGeneration
  alias Cadence.Platform.Repo

  @timeout 5_000

  @impl true
  @spec generations(binary(), binary(), binary(), binary(), binary()) ::
          {:ok, [CredentialGeneration.t()]} | {:error, :delivery_binding_unavailable}
  def generations(org, mission, provider, binding, ref) do
    case Repo.query(
           """
           SELECT leaf.fingerprint, leaf.generation, leaf.state, leaf.expires_at, leaf.overlap_ends_at
           FROM ground_network.provider_delivery_credentials AS credential
           JOIN LATERAL (
             SELECT lifecycle_state, provider_account_id, provider_account_grant_id
             FROM ground_network.mission_providers
             WHERE organization_id = credential.organization_id
               AND mission_id = credential.mission_id
               AND provider_id = credential.provider_id
             ORDER BY version DESC LIMIT 1
           ) AS provider ON provider.lifecycle_state = 'active'
             AND provider.provider_account_id = credential.provider_account_id
             AND provider.provider_account_grant_id = credential.provider_account_grant_id
           JOIN LATERAL (
             SELECT lifecycle_state, mission_id, provider_account_id
             FROM ground_network.provider_account_grants
             WHERE organization_id = credential.organization_id
               AND provider_account_grant_id = credential.provider_account_grant_id
             ORDER BY version DESC LIMIT 1
           ) AS grant_row ON grant_row.lifecycle_state = 'active'
             AND grant_row.mission_id = credential.mission_id
             AND grant_row.provider_account_id = credential.provider_account_id
           JOIN ground_network.provider_accounts AS account
             ON account.organization_id = credential.organization_id
             AND account.provider_account_id = credential.provider_account_id
             AND account.lifecycle_state = 'active'
           LEFT JOIN ground_network.provider_delivery_certificate_generations AS leaf
             ON leaf.credential_ref = credential.credential_ref
             AND (leaf.state IN ('current', 'previous') OR leaf.expires_at > now())
           WHERE credential.organization_id = $1 AND credential.mission_id = $2
             AND credential.provider_id = $3 AND credential.provider_binding_id = $4
             AND credential.credential_ref = $5 AND credential.retired_at IS NULL
           """,
           [org, mission, provider, binding, ref],
           timeout: @timeout
         ) do
      {:ok, %{rows: [_ | _] = rows}} -> {:ok, credential_generations(rows)}
      _unavailable -> {:error, :delivery_binding_unavailable}
    end
  end

  defp credential_generations(rows) do
    for [fingerprint, generation, state, expiry, cutoff] <- rows, is_binary(fingerprint) do
      %CredentialGeneration{
        fingerprint: fingerprint,
        generation: generation,
        state: state,
        expires_at: utc(expiry),
        overlap_ends_at: utc(cutoff)
      }
    end
  end

  defp utc(nil), do: nil
  defp utc(naive), do: DateTime.from_naive!(naive, "Etc/UTC")
end
