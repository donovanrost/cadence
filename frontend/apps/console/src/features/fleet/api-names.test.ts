import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId, scid, spacecraftId } from "@/api/index.ts";
import {
  NAMES_CHUNK,
  fetchSpacecraftNames,
  fetchSpacecraftSearch,
  spacecraftNamesLookup,
  spacecraftNamesSearch,
} from "./api.ts";

const row = { id: "sc-1", name: "AURORA-1", scid: 101 };
const mission = missionId("m-1");

function answer(body: unknown) {
  const fetchMock = vi.fn((_url: string) =>
    Promise.resolve(new Response(JSON.stringify(body), { status: 200 })),
  );
  vi.stubGlobal("fetch", fetchMock);
  return fetchMock;
}
const urlOf = (fetchMock: ReturnType<typeof answer>) => String(fetchMock.mock.calls.at(0)?.at(0));
afterEach(() => vi.unstubAllGlobals());

describe("spacecraft names decoders", () => {
  it("reads a lookup page and a search page with its matched count", () => {
    expect(decode(spacecraftNamesLookup, { names: [row] }).ok).toBe(true);
    const search = decode(spacecraftNamesSearch, { names: [row], matched: 312 });
    expect(search.ok && search.value.matched).toBe(312);
  });

  it("refuses a search without matched, a row without a SCID, a negative SCID and a name that is not text", () => {
    expect(decode(spacecraftNamesSearch, { names: [row] }).ok).toBe(false);
    expect(decode(spacecraftNamesLookup, { names: [{ id: "sc-1", name: "A" }] }).ok).toBe(false);
    expect(decode(spacecraftNamesLookup, { names: [{ ...row, scid: -1 }] }).ok).toBe(false);
    expect(decode(spacecraftNamesLookup, { names: [{ ...row, name: 4 }] }).ok).toBe(false);
  });

  it("refuses more rows than one chunk", () => {
    const names = Array.from({ length: NAMES_CHUNK + 1 }, () => row);
    expect(decode(spacecraftNamesLookup, { names }).ok).toBe(false);
  });
});

describe("spacecraft names reads", () => {
  it("asks by ids, comma separated", async () => {
    const fetchMock = answer({ data: { names: [row] } });
    const result = await fetchSpacecraftNames(mission, {
      ids: [spacecraftId("sc-1"), spacecraftId("sc-2")],
    });
    expect(urlOf(fetchMock)).toContain("/missions/m-1/spacecraft/names?ids=sc-1,sc-2");
    expect(result.ok && result.value).toHaveLength(1);
  });

  it("asks by SCIDs", async () => {
    const fetchMock = answer({ data: { names: [] } });
    await fetchSpacecraftNames(mission, { scids: [scid(312), scid(313)] });
    expect(urlOf(fetchMock)).toContain("scids=312,313");
  });

  it("searches with q and limit 20, returns the next cursor and the matched count", async () => {
    const fetchMock = answer({
      data: { names: [row], matched: 312 },
      meta: { next_cursor: "c2" },
    });
    const result = await fetchSpacecraftSearch(mission, "aur & 1");
    expect(urlOf(fetchMock)).toContain("limit=20");
    expect(urlOf(fetchMock)).toContain("q=aur+%26+1");
    expect(result).toEqual({ ok: true, value: { rows: [row], matched: 312, next: "c2" } });
  });

  it("always sends q, even empty: without it the server answers the whole-mission page", async () => {
    const fetchMock = answer({ data: { names: [], matched: 0 }, meta: null });
    await fetchSpacecraftSearch(mission, "");
    expect(urlOf(fetchMock)).toContain("q=&limit=20");
  });

  it("reports a malformed body as a closed error, never a throw", async () => {
    answer({ data: { names: [{ id: 1 }], matched: 1 } });
    const result = await fetchSpacecraftSearch(mission, "x");
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.error.kind).toBe("malformed");
  });
});
