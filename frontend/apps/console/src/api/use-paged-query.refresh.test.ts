import { describe, expect, it } from "vite-plus/test";
import { flush, items, page, rows, start } from "./paged-query-harness.ts";

describe("usePagedQuery live refresh (QA-2409)", () => {
  it("with 5 pages loaded, one live change is 1 request (QA-2409)", async () => {
    const t = start();
    t.calls[0]?.resolve(page(rows("a", "b"), "c2"));
    await flush();
    for (let n = 1; n < 5; n++) {
      const more = t.query.more();
      t.calls[n]?.resolve(page(rows(`p${n}a`, `p${n}b`), n < 4 ? `c${n + 2}` : null));
      await more;
    }
    expect(t.calls).toHaveLength(5);
    expect(items(t.query)).toHaveLength(10);

    t.query.refetch();
    expect(t.calls).toHaveLength(6);
    expect(t.calls[5]).toMatchObject({ cursor: null });
    expect(items(t.query)).toHaveLength(10);
    t.calls[5]?.resolve(page(rows("new", "a"), "r2", "again"));
    await flush();
    // One request for the change; the loaded rows stay, the first page leads and the cursor is kept.
    expect(t.calls).toHaveLength(6);
    expect(items(t.query)).toEqual([
      "new",
      "a",
      "b",
      "p1a",
      "p1b",
      "p2a",
      "p2b",
      "p3a",
      "p3b",
      "p4a",
      "p4b",
    ]);
    const s = t.query.state.value;
    expect(s.status === "ready" && [s.value.next, s.value.meta, s.value.metas.length]).toEqual([
      null,
      "again",
      5,
    ]);
    t.scope.stop();
  });

  it("a refresh drops rows its first page proves gone, and keeps the Load more cursor", async () => {
    const t = start();
    t.calls[0]?.resolve(page(rows("a", "b", "c"), "c2"));
    await flush();
    const more = t.query.more();
    t.calls[1]?.resolve(page(rows("d", "e"), "c3"));
    await more;
    t.query.refetch();
    // "b" went away: the page lists a, c and a new row, ending at c, which was shown before.
    t.calls[2]?.resolve(page(rows("new", "a", "c"), "r2"));
    await flush();
    expect(items(t.query)).toEqual(["new", "a", "c", "d", "e"]);
    const s = t.query.state.value;
    expect(s.status === "ready" && s.value.next).toBe("c3");
    t.scope.stop();
  });

  it("a refresh whose page shares no row with the list is the page alone", async () => {
    const t = start();
    t.calls[0]?.resolve(page(rows("a", "b"), "c2"));
    await flush();
    const more = t.query.more();
    t.calls[1]?.resolve(page(rows("c"), null));
    await more;
    t.query.refetch();
    t.calls[2]?.resolve(page(rows("x", "y"), "r2"));
    await flush();
    expect(items(t.query)).toEqual(["x", "y"]);
    const s = t.query.state.value;
    expect(s.status === "ready" && s.value.next).toBe("r2");
    t.scope.stop();
  });
});

describe("usePagedQuery tail age (QA-5202)", () => {
  it("rows below a refreshed first page report an older read than the page", async () => {
    const t = start();
    t.calls[0]?.resolve(page(rows("a", "b"), "c2"));
    await flush();
    const first = t.query.state.value;
    expect(first.status === "ready" && first.value.tailReadAt).toBeNull();
    const more = t.query.more();
    t.calls[1]?.resolve(page(rows("c", "d"), "c3"));
    await more;
    await new Promise((r) => setTimeout(r, 5));
    t.query.refetch();
    t.calls[2]?.resolve(page(rows("new", "a"), "r2"));
    await flush();
    const s = t.query.state.value;
    expect(s.status).toBe("ready");
    if (s.status !== "ready") return;
    expect(s.value.tailReadAt).not.toBeNull();
    expect(s.value.tailReadAt?.getTime()).toBeLessThan(s.receivedAt.getTime());
    t.scope.stop();
  });
});
