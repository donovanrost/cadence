import { flushPromises } from "@vue/test-utils";
import { effectScope } from "vue";
import { describe, expect, it, vi } from "vite-plus/test";
import { usePlatformAudit } from "./usePlatformAudit.ts";

const api = vi.hoisted(() => ({ calls: [] as (string | null)[], pages: [] as unknown[] }));
vi.mock("./api.ts", () => ({
  fetchPlatformAudit: (k: { after: string | null }) => {
    api.calls.push(k.after);
    return Promise.resolve(api.pages.shift());
  },
}));

const unreadable = { id: "unreadable--0", unreadable: true, raw: [] };

describe("usePlatformAudit", () => {
  it("appends the next page by cursor and keeps each page's unreadable entry", async () => {
    api.pages.push(
      { ok: true, value: { events: [{ id: "e1" }, unreadable], next: "c1" } },
      { ok: true, value: { events: [{ id: "e2" }, unreadable], next: null } },
    );
    const scope = effectScope();
    const audit = scope.run(() => usePlatformAudit());
    if (!audit) throw new Error("no scope");
    await flushPromises();
    await audit.more();
    const s = audit.state.value;
    expect(api.calls).toEqual([null, "c1"]);
    expect(s.status === "ready" && s.value.items.map((e) => e.id)).toEqual([
      "e1",
      "first:unreadable--0",
      "e2",
      "c1:unreadable--0",
    ]);
    expect(s.status === "ready" && s.value.next).toBeNull();
    scope.stop();
  });
});
