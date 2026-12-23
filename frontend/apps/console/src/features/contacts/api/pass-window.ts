import { requestPage, type ApiResult, type MissionId, type Unshown } from "@/api/index.ts";
import { passReader, type Pass, type Passes } from "./passes.ts";
import { PASS_PAGE_LIMIT, passPageReader } from "../passList.ts";

/** One page of GET /passes; fetchPasses walks them (exported for decoder tests). */
export const passesPageReader = passPageReader(passReader);
/** 100 pages of 500: more than a day of passes at 1,000 spacecraft and 15 stations, several times over. */
export const MAX_PASS_PAGES = 100;
/** Time slices read at once after the first page when the window holds more than a page (DEC-R52-1). */
export const MAX_PASS_SLICES = 8;
const tooManyPages = {
  kind: "malformed",
  message: "the passes read has more pages than expected",
} as const;

type WindowQuery = Readonly<{
  from: Date;
  to: Date;
  spacecraftId?: string;
  station?: string;
  /** R84: only the passes with an open or acknowledged attention item (the server filters). */
  attention?: "open";
  /** The reservation states to read (the server filters); every state when absent. */
  states?: readonly string[];
  /** R84: only these reservations (at most 100). */
  ids?: readonly string[];
  /** The page size of `fetchPassPage`; a walk always reads full pages. */
  limit?: number;
}>;

const pathOf = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/passes`;

function paramsOf(query: WindowQuery) {
  const params = new URLSearchParams({
    from: query.from.toISOString(),
    to: query.to.toISOString(),
    limit: String(query.limit ?? PASS_PAGE_LIMIT),
  });
  if (query.attention) params.set("attention", query.attention);
  if (query.states && query.states.length > 0) params.set("states", query.states.join(","));
  if (query.ids && query.ids.length > 0) params.set("ids", query.ids.join(","));
  if (query.spacecraftId) params.set("spacecraft_id", query.spacecraftId);
  if (query.station) params.set("station", query.station);
  return params;
}

type FirstPage = Readonly<{ value: Passes; nextCursor: string | null }>;

/** A window's first page, then the rest by cursor (bound to the window and filters, api #845). */
async function walk(
  missionId: MissionId,
  query: WindowQuery,
  signal: AbortSignal | undefined,
  seed?: FirstPage,
): Promise<ApiResult<Passes>> {
  const params = paramsOf(query);
  const options = signal ? { signal } : {};
  const page = (cursor: string | null) => {
    if (cursor !== null) params.set("cursor", cursor);
    return requestPage(`${pathOf(missionId)}?${params.toString()}`, passesPageReader, options);
  };
  const first = seed ? { ok: true as const, value: seed } : await page(null);
  if (!first.ok) return first;
  const { from, to, counts } = first.value.value;
  const passes: Pass[] = [...first.value.value.passes];
  const unshown: Unshown[] = [...first.value.value.unshown];
  let cursor = first.value.nextCursor;
  // A safety ceiling, not a window limit (console-eng on #906): a cursor that never ends fails
  // the read, shown with Retry, instead of looping on every invalidation.
  for (let pages = 1; cursor !== null; pages += 1) {
    if (pages >= MAX_PASS_PAGES) return { ok: false, error: tooManyPages };
    const next = await page(cursor);
    if (!next.ok) return next;
    passes.push(...next.value.value.passes);
    unshown.push(...next.value.value.unshown);
    cursor = next.value.nextCursor;
  }
  return { ok: true, value: { from, to, counts, passes, unshown } };
}

/**
 * One page of a window, not the walk: for a read the server has already narrowed (`attention`,
 * `ids`). The page's `counts` are the filtered window's, so `counts.total` says when the page is
 * not all of it.
 */
export async function fetchPassPage(
  missionId: MissionId,
  query: WindowQuery,
  signal?: AbortSignal,
): Promise<ApiResult<Passes>> {
  const page = await requestPage(
    `${pathOf(missionId)}?${paramsOf(query).toString()}`,
    passesPageReader,
    signal ? { signal } : {},
  );
  if (!page.ok) return page;
  const { from, to, counts, passes, unshown } = page.value.value;
  return { ok: true, value: { from, to, counts, passes, unshown } };
}

/**
 * Every pass in the window (#793): no window is shown cut short, and a failed page fails the read.
 * The counts are the whole window's, from the first page.
 *
 * A cursor can only be followed one page at a time, so a long window is not walked: the first page
 * says how many passes there are (`counts.total`), and when more than a page is left the rest of
 * the window, from the first page's last start, is cut into equal time slices read at once, each
 * walked by its own cursor (DEC-R52-1). Serial depth is 1 + the longest slice, not the page count;
 * a pass that spans a cut is read twice and kept once.
 */
export async function fetchPasses(
  missionId: MissionId,
  query: WindowQuery,
  signal?: AbortSignal,
): Promise<ApiResult<Passes>> {
  const first = await requestPage(
    `${pathOf(missionId)}?${paramsOf(query).toString()}`,
    passesPageReader,
    signal ? { signal } : {},
  );
  if (!first.ok) return first;
  const { from, to, counts } = first.value.value;
  const heads = first.value.value.passes;
  const last = heads.at(-1);
  const left = counts.total - heads.length - first.value.value.unshown.length;
  const tailFrom = last ? Date.parse(last.starts_at) : Number.NaN;
  const cuts = Math.min(MAX_PASS_SLICES, Math.ceil(left / PASS_PAGE_LIMIT));
  if (first.value.nextCursor === null || cuts < 2 || !(tailFrom < query.to.getTime()))
    return walk(missionId, query, signal, first.value);
  const step = (query.to.getTime() - tailFrom) / cuts;
  const slices = await Promise.all(
    Array.from({ length: cuts }, (_, i) =>
      walk(
        missionId,
        {
          ...query,
          from: new Date(Math.floor(tailFrom + i * step)),
          to: new Date(i === cuts - 1 ? query.to.getTime() : Math.floor(tailFrom + (i + 1) * step)),
        },
        signal,
      ),
    ),
  );
  const passes = new Map(first.value.value.passes.map((p) => [p.id, p]));
  const unshown = new Map(
    first.value.value.unshown.map((u) => [JSON.stringify([u.kind, u.id]), u]),
  );
  for (const slice of slices) {
    if (!slice.ok) return slice;
    for (const p of slice.value.passes) if (!passes.has(p.id)) passes.set(p.id, p);
    for (const u of slice.value.unshown) unshown.set(JSON.stringify([u.kind, u.id]), u);
  }
  return {
    ok: true,
    value: { from, to, counts, passes: [...passes.values()], unshown: [...unshown.values()] },
  };
}
