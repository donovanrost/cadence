import { decoders as d, vocabularyText } from "@/api/index.ts";
import { plural } from "@/ui";

/**
 * The registered attention sources (`config :cadence_attention, :attention_sources`) in the words
 * an operator uses, never the module or source key. Keyed by the vocabulary, so a source added on
 * the server without a word is a compile error here; one this console doesn't know shows the
 * server's own text.
 */
export const sourceNames = [
  "pass_resolution",
  "uplink_blocked",
  "pass_release",
  "contact_settlement",
  "contact_start",
  "mission_runtime",
  "activation_apply",
  "provider_change",
  "ingress_backpressure",
  "archive_quarantine",
  "job_outcome_unknown",
  "listener_refusal",
  "expired_group",
  "plan_coverage",
  "contact_scid_mismatch",
  "model_approval_withdrawn",
  "provider_ephemeris",
  "provider_archive",
  "relay_refusal",
  "alarm_episodes",
  "fleet_freshness",
  "monitoring_limits",
  "command_queue",
  "setup",
  "change_set_staging",
  "contact_stations",
] as const;

export const SOURCE_WORDS: Readonly<Record<(typeof sourceNames)[number], string>> = {
  pass_resolution: "Pass conflicts",
  uplink_blocked: "Uplink readiness",
  pass_release: "Pass release",
  contact_settlement: "Contact settlement",
  contact_start: "Contact start",
  mission_runtime: "Mission runtime",
  activation_apply: "Activation",
  provider_change: "Provider changes",
  ingress_backpressure: "Ingress backlog",
  archive_quarantine: "Archive quarantine",
  job_outcome_unknown: "Job outcomes",
  listener_refusal: "Listener refusals",
  expired_group: "Expired command groups",
  plan_coverage: "Plan coverage",
  contact_scid_mismatch: "SCID mismatches",
  model_approval_withdrawn: "Withdrawn approvals",
  provider_ephemeris: "Provider ephemeris",
  provider_archive: "Provider archive",
  relay_refusal: "Relay refusals",
  alarm_episodes: "Alarms",
  fleet_freshness: "Fleet freshness",
  monitoring_limits: "Limits",
  command_queue: "Commands",
  setup: "Setup",
  change_set_staging: "Staged changes",
  contact_stations: "Stations",
};

/** A source the server could not read for this load, and why: out of time, or it failed. */
export const unavailableSource = d.object({
  source: d.knownText(sourceNames),
  reason: d.known(["timeout", "failed"] as const),
});
export type UnavailableSource = d.Decoded<typeof unavailableSource>;

/** `meta` of the queue and the `degraded` of the counts: `[]` when every source answered. */
// bound: one entry per attention source, a closed set (`sourceNames` above)
export const unavailableSources = d.array(unavailableSource, 100);

const WHY = { timeout: "did not answer in time", failed: "failed", unrecognized: "did not answer" };

/** The sources by their words, one name each. */
export function unavailableNames(sources: readonly UnavailableSource[]): string[] {
  return sources.map((s) => vocabularyText(s.source, SOURCE_WORDS));
}

/** The line at the top of a partial queue: what could not be read, and that nothing is all clear. */
export function unavailableWords(sources: readonly UnavailableSource[]): string {
  const names = unavailableNames(sources).join(", ");
  return `${plural(sources.length, "source", "sources")} could not be read: ${names}. This queue is incomplete, so an empty list is not an all clear.`;
}

export const unavailableReason = (s: UnavailableSource) =>
  s.reason === "unrecognized" ? WHY.unrecognized : WHY[s.reason];
