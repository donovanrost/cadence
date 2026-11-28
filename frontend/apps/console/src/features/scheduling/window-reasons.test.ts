import { describe, expect, it } from "vite-plus/test";
import { PLAN_REASONS, reasonText } from "./plan-reasons.ts";

/**
 * scheduling.md "Plan detail reason codes" (#256, ground-eng on #1203 at 47d6a42c9): the closed
 * set `unmet[].why` and `demand.spacecraft[].reasons` share, by family.
 */
const DOCUMENTED = {
  window: [
    "window_passed",
    "opportunity_window_in_past",
    "invalid_opportunity_window",
    "opportunity_window_too_large",
    "invalid_datetime",
  ],
  selection: [
    "contact_count_not_met",
    "aggregate_volume_unknown",
    "minimum_data_volume_not_met",
    "selected_contacts_overlap",
    "minimum_separation_not_met",
    "max_gap_exceeded",
  ],
  route: [
    "missing_source_endpoint",
    "missing_downlink_route",
    "missing_downlink_path",
    "missing_provider_spacecraft_reference",
    "missing_transport_version",
    "transport_archived",
    "transport_version_changed",
    "transport_not_active",
    "direct_transport_not_provider_schedulable",
    "provider_route_not_ready",
    "mission_provider_archived",
    "mission_provider_not_active",
    "mission_provider_not_validated",
    "mission_provider_profiles_not_synced",
  ],
  searchSetup: [
    "spacecraft_required",
    "spacecraft_not_found",
    "route_changed",
    "provider_scheduling_route_not_ready",
    "mission_provider_not_found",
    "invalid_provider_version",
    "invalid_provider_context",
    "unknown_provider_client",
    "provider_account_version_not_found",
    "provider_account_grant_not_found",
    "provider_account_grant_revoked",
    "provider_account_grant_binding_mismatch",
  ],
  searchResponse: [
    "invalid_provider_opportunity",
    "provider_opportunity_identity_collision",
    "provider_result_limit_exceeded",
    "malformed_provider_response",
    "malformed_search_result",
    "search_worker_exit",
    "provider_search_failed",
    "provider_search_unavailable",
  ],
  providerError: [
    "invalid_request",
    "authentication_failed",
    "authorization_failed",
    "unsupported_capability",
    "not_found",
    "conflict",
    "no_capacity",
    "provider_not_ready",
    "rate_limited",
    "provider_unavailable",
    "known_timeout",
    "ambiguous_outcome",
    "malformed_response",
    "provider_error",
  ],
} as const;

describe("plan detail reason codes (#256)", () => {
  it("words exactly the documented set: every code, nothing else", () => {
    const documented: string[] = Object.values(DOCUMENTED).flat();
    expect(Object.keys(PLAN_REASONS).sort()).toEqual([...documented].sort());
  });

  it("gives every code its own sentence-case words, never the raw code", () => {
    for (const code of Object.values(DOCUMENTED).flat()) {
      const words = reasonText(code);
      expect(words, code).not.toContain("_");
      expect(words[0], code).toBe(words[0]?.toUpperCase());
    }
  });

  it("words the window codes as console asked", () => {
    expect(reasonText("window_passed")).toBe("The required time has passed");
    expect(reasonText("opportunity_window_in_past")).toBe("The window is already over");
    expect(reasonText("invalid_opportunity_window")).toBe(
      "Too little of the window is left to book",
    );
  });

  it("keeps a code it doesn't know as words, never dropped", () => {
    expect(reasonText("provider_quota_exhausted")).toBe("Provider quota exhausted");
  });
});
