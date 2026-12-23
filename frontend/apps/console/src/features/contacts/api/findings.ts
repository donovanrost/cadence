import type { MissionId } from "@/api/index.ts";
import {
  decoders as d,
  requestPage,
  spacecraftRef,
  stationRef,
  knownText,
  type ApiResult,
  type Decoded,
} from "@/api/index.ts";

/** M22 finding kinds the console titles (contacts.md §contact-findings). */
export const findingKinds = [
  "station_double_booked",
  "booked_into_outage",
  "coverage_gap",
] as const;
export type FindingKind = (typeof findingKinds)[number];

/** §12 A5: the shared station reference. */
const station = d.nullable(stationRef);
const finding = d.object({
  id: d.string,
  kind: knownText(findingKinds),
  severity: d.oneOf(["caution", "critical"] as const),
  at: d.nullable(d.timestamp),
  station,
  message: d.string,
  // bound: a finding names two passes (apps/cadence_contacts/lib/cadence/contacts/contact_findings.ex:132,148)
  passes: d.array(d.object({ id: d.token, starts_at: d.timestamp }), 100),
  /** Coverage gaps name the spacecraft and the gap; D4 folds same-cause gaps by them (ux §7). */
  spacecraft: d.optional(d.nullable(spacecraftRef)),
  gap: d.optional(d.nullable(d.object({ from: d.timestamp, to: d.timestamp, seconds: d.integer }))),
});
/** The most findings one page carries (api #845: limit up to 500). */
export const FINDINGS_PAGE_LIMIT = 500;
/** 100 pages of 500: far more findings than a window can hold at 1,000 spacecraft. */
export const MAX_FINDINGS_PAGES = 100;
export const tooManyPages = {
  kind: "malformed",
  message: "the findings read has more pages than expected",
} as const;
/** One page; `counts` are the whole window's on every page (#793, api #845). */
export const findingsPageReader = d.object({
  counts: d.object({ conflicts: d.integer, gaps: d.integer }),
  // bound: the findings page limit, at most 500 (apps/cadence_web/lib/cadence_web/console/window_page_params.ex:6)
  findings: d.array(finding, FINDINGS_PAGE_LIMIT),
});
export type Findings = Decoded<typeof findingsPageReader>;
export type Finding = Findings["findings"][number];

/**
 * Every finding in the window (#793): pages walked to the server's last cursor with the same
 * window, so D4 folds same-cause gaps over all of them. A failed page fails the read.
 */
export async function fetchFindings(
  missionId: MissionId,
  window: Readonly<{ from: Date; to: Date }>,
  signal?: AbortSignal,
): Promise<ApiResult<Findings>> {
  const q = new URLSearchParams({
    from: window.from.toISOString(),
    to: window.to.toISOString(),
    limit: String(FINDINGS_PAGE_LIMIT),
  });
  const path = `/missions/${encodeURIComponent(missionId)}/contact-findings`;
  const options = signal ? { signal } : {};
  const page = (cursor: string | null) => {
    if (cursor !== null) q.set("cursor", cursor);
    return requestPage(`${path}?${q.toString()}`, findingsPageReader, options);
  };
  const first = await page(null);
  if (!first.ok) return first;
  const findings = [...first.value.value.findings];
  let cursor = first.value.nextCursor;
  // A safety ceiling, not a window limit (as #906 for passes): a cursor that never ends fails the
  // read, shown with Retry, instead of looping on every invalidation.
  for (let pages = 1; cursor !== null; pages += 1) {
    if (pages >= MAX_FINDINGS_PAGES) return { ok: false, error: tooManyPages };
    const next = await page(cursor);
    if (!next.ok) return next;
    findings.push(...next.value.value.findings);
    cursor = next.value.nextCursor;
  }
  return { ok: true, value: { counts: first.value.value.counts, findings } };
}
