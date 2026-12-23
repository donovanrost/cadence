import {
  decoders as d,
  pointId as pointIdReader,
  type Decoded,
  type MissionId,
  type ApiResult,
  request,
} from "@/api/index.ts";

/**
 * M26 verifier series for Uplink U2 (commanding.md §M26): the plotted command's verifier point,
 * one faint line per target (its own samples only, #38), the commanded value dashed and the band
 * dotted. Numeric points plot; others, and transport-only verifiers, say why not.
 */
export const seriesReader = d.object({
  verifier: d.nullable(
    d.object({ position: d.integer, command_id: d.token, command_name: d.nullable(d.string) }),
  ),
  point: d.nullable(
    // Live sends type null for a point the catalog doesn't type (commanding.md says numeric | enum
    // | text): read it, and plot only if the samples are numbers.
    d.object({
      id: d.token,
      name: d.string,
      unit: d.nullable(d.string),
      type: d.nullable(d.known(["numeric", "enum", "text"] as const)),
    }),
  ),
  reason: d.optional(
    d.nullable(d.known(["verified_by_uplink_acknowledgement", "no_verifier"] as const)),
  ),
  commanded: d.nullable(d.object({ value_json: d.string, comparison: d.nullable(d.string) })),
  band: d.nullable(d.object({ min_json: d.nullable(d.string), max_json: d.nullable(d.string) })),
  window: d.nullable(d.object({ from: d.timestamp, to: d.timestamp })),
  // bound: the series selects at most 100 targets (apps/cadence_commanding/lib/cadence/commanding/verifier_series.ex:24,298)
  targets: d.array(
    d.object({
      spacecraft_id: d.token,
      name: d.nullable(d.string),
      verifier_state: d.nullable(d.known(["pending", "satisfied", "failed", "timed_out"] as const)),
      /** U68 R4 (api 45563ffe8): that target's verifier instance; null exactly when the state is. */
      verifier: d.optional(
        d.nullable(
          d.object({
            instance_id: d.token,
            verifier_id: d.token,
            severity: d.nullable(d.knownText(["info", "warning", "error", "critical"] as const)),
            failure_code: d.nullable(
              d.knownText(["timed_out", "failure_criteria_matched"] as const),
            ),
          }),
        ),
      ),
      /** U69 A4a (api, on u68-r3): the instance's deadline and match time; optional until shipped. */
      timeout_at: d.optional(d.nullable(d.timestamp)),
      matched_at: d.optional(d.nullable(d.timestamp)),
      // bound: downsampled to at most 300 samples a target (apps/cadence_commanding/lib/cadence/commanding/verifier_series.ex:25,379)
      samples: d.array(d.object({ t: d.timestamp, value_json: d.nullable(d.string) }), 1_000),
    }),
    100,
  ),
  target_count: d.integer,
  truncated: d.boolean,
  summary: d.object({ met: d.integer, not_met: d.integer, pending: d.integer }),
  /** commanding.md: degraded = the history store didn't answer in 3 s, so samples are empty. */
  telemetry: d.optional(d.known(["ok", "degraded"] as const)),
  /**
   * U51 (api): every telemetry verifier point in the group, with the targets whose own verifiers
   * watch it, by position then verifier order. Plot one with `?point=`; the default is the first.
   */
  points: d.optional(
    d.cut(
      d.object({
        point_id: pointIdReader,
        name: d.string,
        // free-text: the verifier's name ("Mode applied")
        verifier_name: d.string,
        position: d.integer,
        // bound: targets of one group: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
        spacecraft_ids: d.array(d.token, 10_000),
      }),
      50,
      "Verifier points",
    ),
  ),
});

export type VerifierSeries = Decoded<typeof seriesReader>;

export function fetchVerifierSeries(
  missionId: MissionId,
  groupId: string,
  signal?: AbortSignal,
  point?: string,
): Promise<ApiResult<VerifierSeries>> {
  const q = point ? `?point=${encodeURIComponent(point)}` : "";
  return request(
    `/missions/${encodeURIComponent(missionId)}/command-groups/${encodeURIComponent(groupId)}/verifier-series${q}`,
    seriesReader,
    signal ? { signal } : {},
  );
}
