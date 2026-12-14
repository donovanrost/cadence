defmodule CadenceWeb.Console.AttentionActions do
  @moduledoc """
  The operator actions on mission attention items (DECISIONS #54, ux U32), one function per
  action, dispatched by source. Each calls the plane or Platform function that owns the write
  (control for contacts, bookings and command groups; data for the quarantine and lost
  telemetry; Platform for outcome-unknown jobs), then the Reads source for the item the console
  shows. Reads never writes (ADR-025 section 1, DEC-ORCH-23).

  Authorization is the owner's where it has one (control's actions authorize themselves); for the
  data and Platform actions it is `:operate_mission` here, before anything is read or written.
  The answers are `{:ok, item}` or `{:error, reason}` in the shapes the attention controller
  already maps to problems.
  """

  alias Cadence.Control.CommandGroups
  alias Cadence.Control.Contacts
  alias Cadence.Data.Ingress
  alias Cadence.Data.Protocol
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Jobs
  alias Cadence.Platform.Policy
  alias Cadence.Platform.ScopedReadUpdates

  alias Cadence.Reads.{
    ArchiveQuarantineAttention,
    ContactSettlementAttention,
    ContactStartAttention,
    ExpiredGroupAttention,
    IngressBackpressureAttention,
    JobOutcomeUnknownAttention,
    PassResolutionAttention,
    ScidMismatchAttention
  }

  @sources ~w(pass_resolution contact_settlement contact_start ingress_backpressure
              archive_quarantine job_outcome_unknown expired_group contact_scid_mismatch)

  @doc "Whether `source` is a source with operator actions."
  @spec source?(term()) :: boolean()
  def source?(source), do: source in @sources

  @doc "Acknowledges an item (marks it as seen)."
  @spec acknowledge(String.t(), Scope.t(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def acknowledge("pass_resolution", scope, mission, id) do
    with {:ok, row} <- Contacts.acknowledge_booking_conflict(scope, mission, id),
         do: {:ok, PassResolutionAttention.item(row)}
  end

  def acknowledge("contact_settlement", scope, mission, id) do
    with {:ok, %{contact: contact, actor: actor, at: at}} <-
           Contacts.acknowledge_lost_settlement(scope, mission, id),
         do: {:ok, ContactSettlementAttention.resolved_item(contact, actor, at)}
  end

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

  def acknowledge("expired_group", scope, mission, group_id) do
    with {:ok, %{event: event, actor: actor, at: at}} <-
           CommandGroups.acknowledge_expired(scope, mission, group_id),
         do: ExpiredGroupAttention.resolved_item(scope.organization_id, mission, event, actor, at)
  end

  # Only dropped frames (lost telemetry) are acknowledged; a filling buffer clears itself.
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

  # Retry or discard is the answer for these (ux U49, U54).
  def acknowledge(source, _scope, _mission, _id)
      when source in ["archive_quarantine", "job_outcome_unknown"],
      do: {:error, :attention_item_not_open}

  def acknowledge(_source, _scope, _mission, _id), do: {:error, :attention_item_not_found}

  @doc "Resolves an item by hand (`text` says how)."
  @spec resolve(String.t(), Scope.t(), binary(), binary(), String.t()) ::
          {:ok, map()} | {:error, term()}
  def resolve("pass_resolution", scope, mission, id, text) do
    with {:ok, row} <- Contacts.resolve_booking_conflict(scope, mission, id, text),
         do: {:ok, PassResolutionAttention.item(row)}
  end

  # Discard: the entries leave the quarantine, unarchived. The reason is required.
  def resolve("archive_quarantine", scope, mission, id, text) do
    note = String.trim(text || "")

    with {:ok, actor} <- actor(scope, mission),
         :ok <- if(note == "", do: {:error, :reason_required}, else: :ok),
         {:ok, {contact_id, code}} <- parse_quarantine(id),
         %{} = item <-
           ArchiveQuarantineAttention.open_item(scope.organization_id, mission, contact_id, code),
         {:ok, _discarded} <-
           Protocol.discard_quarantine_item(mission, contact_id, code, actor, note) do
      ScopedReadUpdates.publish(:attention_changed, scope.organization_id, mission)
      {:ok, ArchiveQuarantineAttention.resolved_item(item, "discarded", actor, note)}
    else
      nil -> {:error, :attention_item_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  # Close without retry: the job stays as it is. The note is required (for the audit).
  def resolve("job_outcome_unknown", scope, mission, id, text) do
    note = String.trim(text || "")

    with {:ok, actor} <- actor(scope, mission),
         :ok <- if(note == "", do: {:error, :reason_required}, else: :ok) do
      decide_job(scope, mission, id, :closed, actor, note)
    end
  end

  def resolve(_source, _scope, _mission, _id, _text), do: {:error, :attention_item_not_found}

  @doc "Retries an item: a settlement replay, quarantined entries, or an unknown-outcome job."
  @spec retry(String.t(), Scope.t(), binary(), binary()) :: {:ok, map()} | {:error, term()}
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

  # Synchronous: `{:ok, %{item, indexed, still_failing}}`. The item is resolved (`retried`) when
  # nothing still fails; otherwise it's the open item with `last_retry`.
  def retry("archive_quarantine", scope, mission, id) do
    org = scope.organization_id

    with {:ok, actor} <- actor(scope, mission),
         {:ok, {contact_id, code}} <- parse_quarantine(id),
         %{} = before <- ArchiveQuarantineAttention.open_item(org, mission, contact_id, code),
         {:ok, %{indexed: indexed, still_failing: still}} <-
           Protocol.retry_quarantine_item(mission, contact_id, code, actor) do
      ScopedReadUpdates.publish(:attention_changed, org, mission)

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

  @doc """
  Retries an unknown-outcome job: it goes back in the queue, the only way it runs again. The
  caller has the operator's confirmation; `note` is optional.
  """
  @spec retry_job(Scope.t(), binary(), binary(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  def retry_job(scope, mission, id, note) do
    note = if is_binary(note) and String.trim(note) != "", do: String.trim(note)

    with {:ok, actor} <- actor(scope, mission) do
      decide_job(scope, mission, id, :retried, actor, note)
    end
  end

  defp decide_job(scope, mission, id, decision, actor, note) do
    with {:ok, job} <- Jobs.fetch_outcome_unknown_job(mission, id),
         {:ok, row} <- Jobs.decide_outcome_unknown(job, decision, actor, note) do
      ScopedReadUpdates.publish(:attention_changed, scope.organization_id, mission)
      {:ok, JobOutcomeUnknownAttention.decided_item(scope.organization_id, mission, job, row)}
    end
  end

  defp parse_quarantine(id) do
    case Protocol.parse_quarantine_item_id(id) do
      {:ok, key} -> {:ok, key}
      :error -> {:error, :attention_item_not_found}
    end
  end

  # todo(authz): Cedar should decide who may act on these items (any mission operator today).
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
