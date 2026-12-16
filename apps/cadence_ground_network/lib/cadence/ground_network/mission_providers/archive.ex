defmodule Cadence.GroundNetwork.MissionProviders.Archive do
  @moduledoc "Archives a mission provider and deals with its Cadence reservations atomically."

  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy

  alias Cadence.GroundNetwork.Ephemeris
  alias Cadence.GroundNetwork.{ProviderAudit, ProviderSetup}
  alias Cadence.GroundNetwork.ProviderAudit.Contracts.ProviderAuditEntry

  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates

  @audit_batch_size 200

  def archive(scope, mission, provider_id, reason, leave_live?) do
    org = scope.organization_id

    with :ok <-
           Policy.authorize(scope, :manage_mission, %{organization_id: org, mission_id: mission}),
         audit = %{actor: Scope.audit_actor(scope), reason: reason},
         {:ok, {archived, reservations, contacts}} <-
           Repo.transact(fn -> archive_locked(org, mission, provider_id, leave_live?, audit) end) do
      listener().contacts_archived(contacts)
      if reservations != [], do: ScopedReadUpdates.publish(:contacts_changed, org, mission)
      {:ok, archived}
    end
  end

  defp listener, do: Application.fetch_env!(:cadence_ground_network, :archive_listener)

  defp archive_locked(org, mission, provider_id, leave_live?, audit) do
    :ok = ProviderSetup.lock_archive(org, mission, provider_id, :exclusive)
    audit = Map.put(audit, :at, DateTime.utc_now())

    with {:ok, provider} <- ProviderSetup.fetch_provider(org, mission, provider_id),
         {:ok, {ids, contacts}} <-
           listener().prepare(provider, leave_live?, audit),
         {:ok, archived} <-
           ProviderSetup.archive_provider(org, mission, provider_id, audit.reason),
         :ok <- audit_abandonment(archived, ids, audit) do
      Ephemeris.delete_for_provider(org, mission, provider_id)
      {:ok, {archived, ids, contacts}}
    end
  end

  defp audit_abandonment(provider, ids, audit) do
    ids
    |> Enum.sort()
    |> Enum.chunk_every(@audit_batch_size)
    |> Enum.reduce_while(:ok, fn batch, :ok ->
      entry =
        ProviderAuditEntry.new(%{
          organization_id: provider.organization_id,
          mission_id: provider.mission_id,
          provider_id: provider.provider_id,
          provider_account_id: provider.provider_account_id,
          action: "mission_provider.archive",
          outcome: "abandoned_by_archive",
          recorded_at: audit.at,
          actor_document: audit.actor,
          decision_document: %{"reason" => audit.reason, "reservation_ids" => batch}
        })

      case ProviderAudit.append(entry) do
        {:ok, _entry} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
