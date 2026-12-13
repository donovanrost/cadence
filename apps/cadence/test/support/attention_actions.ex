defmodule Cadence.AttentionActions do
  @moduledoc """
  Test stand-in for `CadenceWeb.Console.AttentionActions`, which this app cannot call: the owning
  plane's action, then the Reads source's item, for the sources whose rules these tests assert.
  The web module is covered by the console API tests; keep the two in step.
  """

  alias Cadence.Control.CommandGroups
  alias Cadence.Control.Contacts
  alias Cadence.Control.ModelPromotion
  alias Cadence.Data.Ingress
  alias Cadence.Data.Protocol
  alias Cadence.Management.MissionModels
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Policy

  alias Cadence.Reads.{
    ContactSettlementAttention,
    ContactStartAttention,
    ArchiveQuarantineAttention,
    ExpiredGroupAttention,
    IngressBackpressureAttention,
    PassResolutionAttention,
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

  def acknowledge("pass_resolution", scope, mission, id) do
    with {:ok, row} <- Contacts.acknowledge_booking_conflict(scope, mission, id),
         do: {:ok, PassResolutionAttention.item(row)}
  end

  def acknowledge("ingress_backpressure", scope, mission, id) do
    with {:ok, "frames_dropped", contact, binding} <- IngressBackpressureAttention.parse_id(id),
         {:ok, actor} <- actor(scope, mission),
         {:ok, drop} <-
           Ingress.acknowledge_dropped_frames(mission, {mission, contact, binding}, actor) do
      {:ok, IngressBackpressureAttention.acknowledged_item(scope.organization_id, mission, drop)}
    else
      {:ok, _other_conflict, _contact, _binding} -> {:error, :attention_item_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  def acknowledge(source, _scope, _mission, _id)
      when source in ["archive_quarantine", "job_outcome_unknown"],
      do: {:error, :attention_item_not_open}

  def resolve("pass_resolution", scope, mission, id, text) do
    with {:ok, row} <- Contacts.resolve_booking_conflict(scope, mission, id, text),
         do: {:ok, PassResolutionAttention.item(row)}
  end

  def resolve("archive_quarantine", scope, mission, id, text) do
    note = String.trim(text || "")

    with {:ok, actor} <- actor(scope, mission),
         :ok <- if(note == "", do: {:error, :reason_required}, else: :ok),
         {:ok, {contact_id, code}} <- parse_quarantine(id),
         %{} = item <-
           ArchiveQuarantineAttention.open_item(scope.organization_id, mission, contact_id, code),
         {:ok, _discarded} <-
           Protocol.discard_quarantine_item(mission, contact_id, code, actor, note) do
      {:ok, ArchiveQuarantineAttention.resolved_item(item, "discarded", actor, note)}
    else
      nil -> {:error, :attention_item_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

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

  def retry("archive_quarantine", scope, mission, id) do
    org = scope.organization_id

    with {:ok, actor} <- actor(scope, mission),
         {:ok, {contact_id, code}} <- parse_quarantine(id),
         %{} = before <- ArchiveQuarantineAttention.open_item(org, mission, contact_id, code),
         {:ok, %{indexed: indexed, still_failing: still}} <-
           Protocol.retry_quarantine_item(mission, contact_id, code, actor) do
      item =
        ArchiveQuarantineAttention.open_item(org, mission, contact_id, code) ||
          ArchiveQuarantineAttention.resolved_item(before, "retried", actor, nil)

      {:ok, %{item: item, indexed: indexed, still_failing: still}}
    else
      nil -> {:error, :attention_item_not_found}
      {:error, reason} -> {:error, reason}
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

  defp parse_quarantine(id) do
    case Protocol.parse_quarantine_item_id(id) do
      {:ok, key} -> {:ok, key}
      :error -> {:error, :attention_item_not_found}
    end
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
