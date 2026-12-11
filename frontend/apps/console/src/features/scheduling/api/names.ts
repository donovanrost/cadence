import type { MissionId } from "@/api/index.ts";
import { decoders as d, requestPage, type Decoded, type PageFetcher } from "@/api/index.ts";

const PAGE = 500;
const nameRow = d.object({ id: d.token, name: d.string, scid: d.nullable(d.integer) });
export type NameRow = Decoded<typeof nameRow>;
const namesPage = d.object({ names: d.array(nameRow, PAGE) });

/** `GET …/spacecraft/names` (#847): a page of names, sorted by name then id. Contract: setup.md. */
export const fetchNames: PageFetcher<MissionId, NameRow, undefined> = async (
  missionId,
  cursor,
  signal,
) => {
  const q = cursor ? `?cursor=${encodeURIComponent(cursor)}` : "";
  const r = await requestPage(
    `/missions/${encodeURIComponent(missionId)}/spacecraft/names${q}`,
    namesPage,
    { signal },
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.value.names, next: r.value.nextCursor, meta: undefined },
  };
};
