import { actor, decoders as d, type Decoded } from "@/api/index.ts";

/** Provider-change fields (ProviderReservationChanges' document keys); values are JSON text. */
export const changeFields = [
  "starts_at",
  "ends_at",
  "ground_station_ref",
  "antenna_or_service_pool_ref",
  "service_profile_ref",
  "delivery_profile_ref",
  "spacecraft_ref",
  "pass_phase",
  "status",
] as const;
const providerChangeFields = {
  id: d.token,
  classification: d.knownText([
    "approval_required",
    "acknowledgment_required",
    "configuration_failure",
    "policy_accept",
  ] as const),
  // Domain's lifecycle plus expired (api, L14 flown passes); an unknown one reads as evidence only.
  state: d.knownText([
    "pending_approval",
    "acknowledgment_required",
    "configuration_failure",
    "expired",
    "approved",
    "rejected",
    "acknowledged",
    "superseded",
    "policy_accepted",
    "observed",
    "apply_failed",
    // #133 (#1225): the expiry sweep closed it, undecided, once the pass ended.
    "expired_undecided",
  ] as const),
  deadline_at: d.nullable(d.timestamp),
  provider_revision: d.nullable(d.integer),
  // The decision's guard, sent back verbatim with approve / reject / acknowledge.
  proposal_hash: d.string,
  already_effective: d.boolean,
  // bound: one entry per changed field of a closed set of nine (`changeFields` above)
  fields: d.array(
    d.object({
      field: d.knownText(changeFields),
      // free-text: a server label for the field when it has one (null today)
      label: d.nullable(d.string),
      before_json: d.nullable(d.string),
      after_json: d.nullable(d.string),
    }),
    50,
  ),
} as const;
export const providerChangeReader = d.object(providerChangeFields);

export type ProviderChange = Decoded<typeof providerChangeReader>;
/** A pass change's resolution actions (contacts.md): its decided lifecycle state. */
export const passChangeActions = [
  "approved",
  "rejected",
  "acknowledged",
  "superseded",
  "policy_accepted",
  "observed",
  "apply_failed",
  "expired_undecided",
] as const;
/** GET /passes/:id provider_changes[] (api, L14 flown passes): the change plus when it was raised. */
export const passChangeReader = d.object({
  ...providerChangeFields,
  raised_at: d.timestamp,
  resolution: d.nullable(
    d.object({
      // The decision (contacts.md, pass provider_changes); rule 3: a new one degrades, not the read.
      action: d.knownText(passChangeActions),
      by: d.nullable(actor),
      at: d.timestamp,
      // free-text: the decider's reason
      reason: d.nullable(d.string),
    }),
  ),
});
export type PassChange = Decoded<typeof passChangeReader>;
