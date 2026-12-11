import type { Ref } from "vue";
import { useCsvExport } from "@/api";
import { fetchAudit, type AuditQuery } from "./api.ts";
import { allEvents, auditCsv, auditFileName, exportCap, unreadNote } from "./export.ts";
import { formatCount } from "@/ui";

/** Audit Export CSV: walk the filter's pages, build the CSV client-side, hand the file over. */
export function useAuditExport(
  query: Readonly<Ref<AuditQuery | null>>,
  orgSlug: Readonly<Ref<string>>,
) {
  return useCsvExport(() => {
    const q = query.value;
    if (!q) return null;
    const signal = new AbortController().signal;
    return allEvents(q, (page) => fetchAudit(page, signal)).then((r) => {
      if (!r.ok) return r;
      const parts = [
        r.value.capped
          ? `Exported the first ${formatCount(exportCap)} events. Narrow the range or filters for the rest.`
          : null,
        // ux U86: never a silent short file.
        r.value.unshown > 0 ? unreadNote(r.value.unshown) : null,
      ].filter((p): p is string => p !== null);
      return {
        ok: true as const,
        value: {
          name: auditFileName(orgSlug.value, q),
          text: auditCsv(r.value.events),
          note: parts.length
            ? {
                tone: r.value.unshown > 0 ? ("caution" as const) : ("info" as const),
                text: parts.join(" "),
              }
            : null,
        },
      };
    });
  });
}

export type AuditExport = ReturnType<typeof useAuditExport>;
