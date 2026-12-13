defmodule Cadence.AttentionActions do
  @moduledoc """
  Test stand-in for `CadenceWeb.Console.AttentionActions`, which this app cannot call: the owning
  plane's action, then the Reads source's item, for the sources whose rules these tests assert.
  The web module is covered by the console API tests; keep the two in step.
  """

  alias Cadence.Control.CommandGroups
  alias Cadence.Control.Contacts
  alias Cadence.Control.ModelPromotion
  alias Cadence.Management.MissionModels
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Policy

  alias Cadence.Reads.{
    ContactSettlementAttention,
    ContactStartAttention,
    ExpiredGroupAttention,
    JobOutcomeUnknownAttention,
    MissionModelApprovals,
    ScidMismatchAttention
  }

  def acknowledge("contact_start", scope, mission, id) do
    with {:ok, %{contact: contact, actor: actor, at: at}} <-
           Contacts.acknowledge_missed_contact_start(scope, mission, id),
         do:
           {:ok,
            ContactStartAttention.resolved_item(
              contact,
              scope.organization_id,
              mission,
              actor,
              at
            )}
  end

  def acknowledge("contact_settlement", scope, mission, id) do
    with {:ok, %{contact: contact, actor: actor, at: at}} <-
           Contacts.acknowledge_lost_settlement(scope, mission, id),
         do: {:ok, ContactSettlementAttention.resolved_item(contact, actor, at)}
  end

  def acknowledge("contact_scid_mismatch", scope, mission, id) do
    with {:ok, %{contact: contact, actor: actor, at: at}} <-
           Contacts.acknowledge_scid_mismatch(scope, mission, id),
         do:
           {:ok,
            ScidMismatchAttention.resolved_item(
              scope.organization_id,
              mission,
              contact,
              actor,
              at
            )}
  end

  def acknowledge("expired_group", scope, mission, id) do
    with {:ok, %{event: event, actor: actor, at: at}} <-
           CommandGroups.acknowledge_expired(scope, mission, id),
         do: ExpiredGroupAttention.resolved_item(scope.organization_id, mission, event, actor, at)
  end

  def acknowledge("job_outcome_unknown", _scope, _mission, _id),
    do: {:error, :attention_item_not_open}

  def resolve("job_outcome_unknown", scope, mission, id, text) do
    note = String.trim(text || "")

    with {:ok, actor} <- actor(scope, mission),
         :ok <- if(note == "", do: {:error, :reason_required}, else: :ok) do
      decide_job(scope, mission, id, :closed, actor, note)
    end
  end

  def resolve(_source, _scope, _mission, _id, _text), do: {:error, :attention_item_not_found}

  def retry("contact_settlement", scope, mission, id) do
    org = scope.organization_id

    case Contacts.retry_contact_settlement(scope, mission, id) do
      {:ok, updated} ->
        {:ok, ContactSettlementAttention.open_item(org, mission, updated)}

      {:error, {:retry_not_manual, contact}} ->
        {:error, {:retry_not_manual, ContactSettlementAttention.open_item(org, mission, contact)}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def retry(_source, _scope, _mission, _id), do: {:error, :attention_item_not_found}

  def retry_job(scope, mission, id, confirmed, note) do
    note = if is_binary(note) and String.trim(note) != "", do: String.trim(note)

    with {:ok, actor} <- actor(scope, mission),
         :ok <- if(confirmed == true, do: :ok, else: {:error, :confirmation_required}) do
      decide_job(scope, mission, id, :retried, actor, note)
    end
  end

  def approve_revision(scope, mission_id, id, report_id, operation_id \\ nil) do
    retroactive = ModelPromotion.revision_running?(scope.organization_id, mission_id, id)

    scope
    |> MissionModels.approve_revision(mission_id, id, report_id,
      retroactive: retroactive,
      operation_id: operation_id
    )
    |> MissionModelApprovals.approval_result(scope.organization_id)
  end

  defp decide_job(scope, mission, id, decision, actor, note) do
    with {:ok, job} <- Jobs.fetch_outcome_unknown_job(mission, id),
         {:ok, row} <- Jobs.decide_outcome_unknown(job, decision, actor, note) do
      {:ok, JobOutcomeUnknownAttention.decided_item(scope.organization_id, mission, job, row)}
    end
  end

  defp actor(%Scope{user: %{user_id: id, display_name: name}} = scope, mission) do
    with :ok <-
           Policy.authorize(scope, :operate_mission, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }),
         do: {:ok, %{"kind" => "user", "id" => id, "name" => name}}
  end

  defp actor(%Scope{}, _mission), do: {:error, :forbidden}
end
