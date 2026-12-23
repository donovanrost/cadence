import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId as missionIdReader, decode, scidParam, type Scid } from "@/api/index.ts";
import { fetchAwaitingGo, preflightReader, type Preflight } from "../groups/api/index.ts";
import { groupOf, showBody } from "../groups/fixtures.ts";
import { namelessLine, phoneGoBlocked, yourGoWords } from "./yourGo.ts";

const review = (checks: unknown[]): Preflight => {
  const r = decode(preflightReader, {
    valid: true,
    digest: "d",
    members: 1,
    second_go_required: true,
    targets: [],
    checks,
  });
  if (!r.ok) throw r.error;
  return r.value;
};
const names = (id: string | null) => (id === "user-1" ? "Mira K." : "Someone");
const reply = (body: unknown) =>
  new Response(JSON.stringify({ data: body }), {
    status: 200,
    headers: { "content-type": "application/json" },
  });

describe("Mobile 'Your GO is requested' (Mobile.md §3)", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("reads the request, its re-check and its HOLDs in one request, by SCID (QA-11701)", async () => {
    const asked: string[] = [];
    const fetch = vi.fn((url: string) => {
      asked.push(decodeURIComponent(url));
      return Promise.resolve(
        reply({
          group: { ...showBody, id: "grp-old" },
          review: {
            valid: true,
            digest: "d",
            members: 1,
            second_go_required: true,
            targets: [],
            checks: [],
          },
          holds: [],
        }),
      );
    });
    vi.stubGlobal("fetch", fetch);
    const r = await fetchAwaitingGo(missionIdReader("m"), scidParam("204") as Scid);
    expect(r.ok && r.value?.group.id).toBe("grp-old");
    expect(r.ok && r.value?.review.digest).toBe("d");
    expect(asked).toHaveLength(1);
    expect(asked[0]).toMatch(/\/command-groups\/awaiting-go\?target=scid:204$/);
  });

  it("is null when nothing awaits the viewer on that craft", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(() => Promise.resolve(reply(null))),
    );
    const r = await fetchAwaitingGo(missionIdReader("m"), scidParam("204") as Scid);
    expect(r.ok && r.value).toBeNull();
  });

  it("words the block and says when GO has to go through the full review", () => {
    const g = groupOf({ target_count: 4, member_count: 4 });
    const w = yourGoWords(g, names, new Date("2026-11-08T02:12:00Z"));
    expect([w.title, w.by, w.release, w.stack, w.confirm]).toEqual([
      "Reset watchdogs · 4 spacecraft",
      "Mira K. · T+00:12:00",
      "Each target at its next AOS.",
      ["01 FORCE_WATCHDOG"],
      "Sign GO for 4 targets and 4 uplinks?",
    ]);
    // ux on #580: a large count takes its thousands separator.
    expect(
      yourGoWords(groupOf({ target_count: 1200, member_count: 1200 }), names, new Date()).title,
    ).toBe("Reset watchdogs · 1,200 spacecraft");
    expect(phoneGoBlocked(g, null, [], "user-1", true, names)).toMatch(/your own request/);
    expect(phoneGoBlocked(g, null, [], "user-9", true, names)).toBe("Re-checking before GO…");
    // #795: the HOLD acks are their own read; GO waits for it as it waits for the re-check.
    expect(phoneGoBlocked(g, review([]), null, "user-9", true, names)).toBe(
      "Re-checking before GO…",
    );
    const noGo = review([{ key: "catalog", result: "no_go", per_target: [], evidence: {} }]);
    expect(phoneGoBlocked(g, noGo, [], "user-9", true, names)).toBe(
      "The Catalog re-check is NO-GO.",
    );
    expect(phoneGoBlocked(g, review([]), [], "user-9", true, names)).toBeNull();
  });

  it("cautions about targets with no name without blocking GO, ids kept for Technical details (#237)", () => {
    const g = groupOf({});
    expect(namelessLine(g)).toBeNull();
    const target = showBody.targets[0];
    if (!target) throw new Error("fixture");
    const one = groupOf({ targets: [{ ...target, name: null }] });
    expect(namelessLine(one)).toBe(
      "This console can't show the name of 1 target spacecraft. Check its id in Technical details before you give GO.",
    );
    const two = groupOf({
      targets: [
        { ...target, name: null },
        { ...target, spacecraft_id: "sc-9", name: null },
      ],
    });
    expect(namelessLine(two)).toMatch(/of 2 target spacecraft\. Check their ids/);
    expect(phoneGoBlocked(one, review([]), [], "user-9", true, names)).toBeNull();
    // #1064: the count is the whole group's (targets_page.unnamed), whatever the first page holds.
    const paged = groupOf({
      targets: [{ ...target }],
      target_count: 1_500,
      targets_page: { total: 1_500, unnamed: 1_200, revision: 1, next_cursor: "c1" },
    });
    expect(namelessLine(paged)).toBe(
      "This console can't show the name of 1,200 target spacecraft. Check their ids in Technical details before you give GO.",
    );
  });
});
