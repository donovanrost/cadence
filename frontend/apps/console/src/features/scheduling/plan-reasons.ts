import { isKeyOf } from "@/api";

/**
 * Why a requirement isn't met: plan detail's `unmet[].why` and `demand.spacecraft[].reasons` share
 * one closed set (scheduling.md "Plan detail reason codes", #256 / #1203). One entry per code,
 * grouped by the doc's families. A code this console doesn't know yet still reads as words.
 */

/** Requirement window: ended, or nothing left to search. */
const WINDOW = {
  window_passed: "The required time has passed",
  opportunity_window_in_past: "The window is already over",
  invalid_opportunity_window: "Too little of the window is left to book",
  opportunity_window_too_large: "The window is longer than a provider search allows",
  invalid_datetime: "The window's times can't be read",
} as const;

/** Selection: what was chosen doesn't meet the rule. */
const SELECTION = {
  contact_count_not_met: "Fewer contacts than the rule needs",
  aggregate_volume_unknown: "Expected volume unknown",
  minimum_data_volume_not_met: "Less data than the rule needs",
  selected_contacts_overlap: "The chosen passes overlap",
  minimum_separation_not_met: "Passes are closer together than the rule allows",
  // #74 (domain 1cf19879); provisional words until ux rules.
  max_gap_exceeded: "A gap between contacts is longer than the rule allows",
} as const;

/** Route readiness: the spacecraft's route can't be searched yet. */
const ROUTE = {
  missing_source_endpoint: "No source endpoint for this spacecraft",
  missing_downlink_route: "No downlink route",
  missing_downlink_path: "No downlink path",
  missing_provider_spacecraft_reference: "The provider doesn't know this spacecraft yet",
  missing_transport_version: "The route's transport has no version",
  transport_archived: "The route's transport is archived",
  transport_version_changed: "The route's transport changed",
  transport_not_active: "The route's transport isn't active",
  direct_transport_not_provider_schedulable:
    "A direct transport can't be booked through a provider",
  provider_route_not_ready: "The provider route isn't ready",
  mission_provider_archived: "The provider is archived for this mission",
  mission_provider_not_active: "The provider isn't active for this mission",
  mission_provider_not_validated: "The provider isn't validated for this mission",
  mission_provider_profiles_not_synced: "The provider's profiles aren't synced",
} as const;

/** Search setup: the search couldn't start. */
const SEARCH_SETUP = {
  spacecraft_required: "No spacecraft named for the search",
  spacecraft_not_found: "Spacecraft not found",
  route_changed: "The route changed during the search",
  provider_scheduling_route_not_ready: "The provider route isn't ready to search",
  mission_provider_not_found: "No such provider for this mission",
  invalid_provider_version: "The provider's version isn't valid",
  invalid_provider_context: "The provider's settings aren't valid",
  unknown_provider_client: "No connector for this provider",
  provider_account_version_not_found: "The provider account's version wasn't found",
  provider_account_grant_not_found: "No provider account is granted to this mission",
  provider_account_grant_revoked: "The provider account grant was revoked",
  provider_account_grant_binding_mismatch: "The provider account grant doesn't match the provider",
} as const;

/** Search response and worker: the search ran, but its answer can't be used. */
const SEARCH_RESPONSE = {
  invalid_provider_opportunity: "The provider sent a pass that isn't valid",
  provider_opportunity_identity_collision: "The provider sent two passes with one id",
  provider_result_limit_exceeded: "The provider sent more passes than a search allows",
  malformed_provider_response: "The provider's answer couldn't be read",
  malformed_search_result: "The search result couldn't be read",
  search_worker_exit: "The search stopped before it finished",
  provider_search_failed: "The provider search failed",
  provider_search_unavailable: "The provider search wasn't available",
} as const;

/** Provider error category: the provider's own answer, normalized. */
const PROVIDER_ERROR = {
  invalid_request: "The provider refused the request as invalid",
  authentication_failed: "The provider didn't accept the credentials",
  authorization_failed: "The provider refused access",
  unsupported_capability: "The provider doesn't support this search",
  not_found: "The provider didn't find it",
  conflict: "The provider reported a conflict",
  no_capacity: "The provider has no capacity",
  provider_not_ready: "The provider isn't ready",
  rate_limited: "The provider is limiting requests",
  provider_unavailable: "The provider is unavailable",
  known_timeout: "The provider timed out",
  ambiguous_outcome: "The provider's answer was unclear",
  malformed_response: "The provider's answer couldn't be read",
  provider_error: "The provider reported an error",
} as const;

export const PLAN_REASONS = {
  ...WINDOW,
  ...SELECTION,
  ...ROUTE,
  ...SEARCH_SETUP,
  ...SEARCH_RESPONSE,
  ...PROVIDER_ERROR,
} as const;

/** The closed union of plan reason codes (scheduling.md "Plan detail reason codes"). */
export type PlanReason = keyof typeof PLAN_REASONS;

/** Plain words for a reason code; unknown codes are shown as words, never dropped. */
export function reasonText(code: string): string {
  return isKeyOf(PLAN_REASONS, code)
    ? PLAN_REASONS[code]
    : code.replaceAll("_", " ").replace(/^\w/, (c) => c.toUpperCase());
}
