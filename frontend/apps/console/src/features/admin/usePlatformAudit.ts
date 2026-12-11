import { usePagedQuery, type PageFetcher } from "@/api";
import { fetchPlatformAudit, type PlatformAuditEvent, type UnreadableAuditEvent } from "./api.ts";

export type PlatformAuditRow = PlatformAuditEvent | UnreadableAuditEvent;

/**
 * An event the reader couldn't decode is numbered within its page, so its id would repeat on the
 * next page and `usePagedQuery` would keep one of them: the page's cursor makes it unique.
 */
const fetchPage: PageFetcher<true, PlatformAuditRow, null> = async (_key, cursor, signal) => {
  const r = await fetchPlatformAudit({ after: cursor }, signal);
  if (!r.ok) return r;
  const items = r.value.events.map((e) =>
    e.id.startsWith("unreadable-") ? { ...e, id: `${cursor ?? "first"}:${e.id}` } : e,
  );
  return { ok: true, value: { items, next: r.value.next, meta: null } };
};

/** The platform audit in pages (Admin › Audit): Load older appends the next page. */
export const usePlatformAudit = () =>
  usePagedQuery<true, PlatformAuditRow, null>(
    () => true,
    fetchPage,
    (e) => e.id,
  );
