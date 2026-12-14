defmodule Cadence.Reads.ActionQueue.SourceKeys do
  @moduledoc """
  The source-specific keys an attention item carries on the wire, beside the shared ones
  (`Cadence.Reads.ActionQueue.AttentionItems.object/2`), for the sources that flatten as is.
  `contact_start` and `provider_change` shape theirs in `AttentionItems`.
  """

  @keys %{
    # E2 (#546; U109): a craft on a revision whose approval was withdrawn; its facts nest in
    # `withdrawal` (console's now/withdrawnComposition.ts).
    "model_approval_withdrawn" => [:spacecraft_id, :severity, :withdrawal],
    # #972: a provider that can't use some spacecraft's current orbit, grouped by cause
    # (`conflict`); the full spacecraft list is paged by the providers ephemeris read.
    "provider_ephemeris" => [:spacecraft_count, :reason, :next_retry_at],
    # #1211: origin craft whose relayed packets are refused, grouped by relay and cause; the craft
    # of a relay are paged by the protocol-anomalies open-refusals read.
    "relay_refusal" => [
      :relay,
      :spacecraft_count,
      :reason,
      :refusals,
      :last_refused_at,
      :receipts,
      :truncated
    ],
    "provider_archive" => [:title, :provider, :reservation_count, :passes],
    # ux U61: a day nearing its first window with nothing being booked. Per-viewer fields
    # (viewer_can_approve, viewer_can_book) are the console's.
    "plan_coverage" => [
      :day,
      :first_window_at,
      :severity,
      :requirements_count,
      :plan,
      :approvers
    ],
    # DECISIONS #71 / ux U37: telemetry still on disk, not stored. The pass has ended, so the row
    # is always P2; nothing expires it (the journal keeps it) and Cadence retries by itself.
    "contact_settlement" => [
      :reason,
      :failure_kind,
      :failure_message,
      :realized_contact_id,
      :spacecraft_id,
      :ends_at,
      :deadline_at,
      :journal,
      :backlog,
      :expires_at,
      :retry,
      :attempts,
      :next_attempt_at,
      :last_attempt_at,
      :first_failure_kind
    ],
    # 2026-11-12 / ux U38: the mission's runtime hasn't applied its active generation.
    "mission_runtime" => [
      :reason,
      :failure_message,
      :desired_generation,
      :applied_generation,
      :since,
      :activated_at,
      :change_set_id,
      # U91: what a spec mismatch failed to verify, and the pass the failure costs.
      :reason_detail,
      :next_pass
    ],
    # Director C / ux U41: an approved activation whose apply failed or stalled (Retry apply).
    "activation_apply" => [
      :error_code,
      :error,
      :retryable,
      :activation_request_id,
      :summary,
      :kind,
      :spacecraft_ids,
      :spacecraft_count,
      :runtime_not_applied,
      :since,
      :approved_by,
      :approved_at
    ],
    # DECISIONS #83 / ux U47: a contact's ingest buffer filling, or frames lost; ux U66: the
    # journal's disk filling (`journal_disk`, the only key that item carries here).
    "ingress_backpressure" => [
      :realized_contact_id,
      :contact_label,
      :ends_at,
      :transport,
      :journal_usage,
      :drops,
      :diagnostics,
      :journal_disk
    ],
    # #87 / ux U50: connections a shared listener refused, one row per open pass on it.
    "listener_refusal" => [
      :realized_contact_id,
      :path_id,
      :spacecraft_id,
      :ends_at,
      :provider_profile_id,
      :provider_profile_name,
      # #990: who sets the listener's source allowlist ("provider" | "transport") and its transport.
      :allowlist_source,
      :transport_id,
      :last_refused_at,
      :refused_count,
      :last_refusal,
      :own_quiet_since,
      :connected,
      :shared_with,
      :listener_endpoint,
      :refusals_per_minute,
      :second_connections_refused
    ],
    # DECISIONS #88 / ux U49: archive entries that couldn't be indexed (P2, no due time).
    "archive_quarantine" => [
      :realized_contact_id,
      :spacecraft_id,
      :ends_at,
      :error_code,
      :error,
      :counts,
      :stored_without_archive,
      :first_received_at,
      :last_received_at,
      :last_seen_at,
      :actions,
      :last_retry
    ],
    # ux U54: a job Cadence stopped during, outcome unknown (P2; P1 near or during its pass).
    "job_outcome_unknown" => [
      :spacecraft_id,
      :ends_at,
      :job,
      :words,
      :started_at,
      :found_at,
      :actions
    ],
    # ux U75 / DECISIONS #97: a command group whose deadline passed before all of it went out.
    "expired_group" => [
      :group,
      :spacecraft_id,
      :target_count,
      :sent,
      :total,
      :expired_at,
      :actions
    ]
  }

  @doc "The item's source-specific keys (`%{}` for a source with none)."
  @spec take(map()) :: map()
  def take(%{source: source} = attention) do
    case Map.fetch(@keys, source) do
      {:ok, keys} -> Map.take(attention, keys)
      :error -> %{}
    end
  end

  def take(_attention), do: %{}
end
