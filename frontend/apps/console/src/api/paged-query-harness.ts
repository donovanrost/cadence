import { effectScope, nextTick, ref } from "vue";
import type { ApiResult } from "./http.ts";
import { usePagedQuery, type Page } from "./use-paged-query.ts";

export type Row = Readonly<{ id: string; v: number }>;
type Call = Readonly<{
  key: string;
  cursor: string | null;
  signal: AbortSignal;
  resolve: (value: ApiResult<Page<Row, string>>) => void;
}>;

/** Every page request waits until the test answers it. */
export function harness() {
  const calls: Call[] = [];
  const fetchPage = (key: string, cursor: string | null, signal: AbortSignal) =>
    new Promise<ApiResult<Page<Row, string>>>((resolve) =>
      calls.push({ key, cursor, signal, resolve }),
    );
  return { calls, fetchPage };
}

export const rows = (...ids: string[]) => ids.map((id) => ({ id, v: 1 }));
export const page = (
  items: Row[],
  next: string | null,
  meta = "m",
): ApiResult<Page<Row, string>> => ({
  ok: true,
  value: { items, next, meta },
});
export const failed: ApiResult<never> = {
  ok: false,
  error: { kind: "unavailable", status: 503, message: "down" },
};
export const flush = async () => {
  for (let i = 0; i < 4; i++) await Promise.resolve();
  await nextTick();
};

export function start(key = ref<string | null>("k")) {
  const h = harness();
  const scope = effectScope();
  const query = scope.run(() => usePagedQuery(key, h.fetchPage, (r) => r.id));
  if (!query) throw new Error("no query");
  return { ...h, key, scope, query };
}

export const items = (q: ReturnType<typeof start>["query"]) =>
  q.state.value.status === "ready" ? q.state.value.value.items.map((r) => r.id) : null;
