import type { Ref } from "vue";
import { useCsvExport } from "@/api";
import { fetchLost, type ReviewKey, type ReviewSummary } from "./api.ts";
import { allLost, reviewCsv, reviewFileName } from "./export.ts";

/** K3 Export CSV: walk every lost-pass page, build the CSV client-side, hand the file over. */
export function useReviewExport(
  key: Readonly<Ref<ReviewKey>>,
  missionSlug: Readonly<Ref<string>>,
  summary: Readonly<Ref<ReviewSummary | null>>,
) {
  return useCsvExport(() => {
    const s = summary.value;
    if (!s) return null;
    const controller = new AbortController();
    const k = key.value;
    return allLost(k, (page) => fetchLost(page, controller.signal)).then((lost) =>
      lost.ok
        ? {
            ok: true as const,
            value: {
              name: reviewFileName(missionSlug.value, k, s.from, s.to),
              text: reviewCsv(lost.value),
            },
          }
        : lost,
    );
  });
}
