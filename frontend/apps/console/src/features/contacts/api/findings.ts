import type { MissionId } from "@/api/index.ts";
import { requestPage, type ApiResult } from "@/api/index.ts";
import {
  FINDINGS_PAGE_LIMIT,
  MAX_FINDINGS_PAGES,
  tooManyPages,
  findingsPageReader,
  type Findings,
} from "../findings.ts";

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
