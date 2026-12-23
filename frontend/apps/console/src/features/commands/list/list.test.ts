import { describe, expect, it } from "vite-plus/test";
import { emptyTabLine, headlineOf, tabFromQuery } from "./list.ts";

const counts = (
  over: Partial<Record<"awaiting" | "pending" | "queued" | "closed", number>> = {},
) => ({
  awaiting: 0,
  pending: 0,
  queued: 0,
  closed: 0,
  ...over,
});

describe("the headline says what the server counted (QA-2414)", () => {
  it("names the GOs that wait for you, then those waiting for anyone", () => {
    expect(headlineOf(counts({ awaiting: 2, pending: 5 }))).toBe("2 await your GO");
    expect(headlineOf(counts({ pending: 5 }))).toBe("5 waiting for a GO");
  });

  it("says nothing waits only from counts of 0, never without counts", () => {
    expect(headlineOf(counts())).toBe("No requests waiting");
    expect(headlineOf(null)).toBe("Commands");
  });
});

describe("an empty tab", () => {
  it("is empty only when the server counted 0 in it", () => {
    expect(emptyTabLine("awaiting", counts({ pending: 3 }))).toBe("Nothing awaits your GO.");
    expect(emptyTabLine("closed", counts({ closed: 0 }))).toBe("Nothing closed yet.");
  });

  it("is never called empty without a count, or against one", () => {
    expect(emptyTabLine("awaiting", null)).not.toContain("Nothing awaits");
    expect(emptyTabLine("awaiting", counts({ awaiting: 1 }))).not.toContain("Nothing awaits");
  });
});

describe("the tab in the address", () => {
  it("maps ?awaiting=me to the GO queue and defaults to waiting", () => {
    expect(tabFromQuery({ awaiting: "me" })).toBe("awaiting");
    expect(tabFromQuery({ tab: "closed" })).toBe("closed");
    expect(tabFromQuery({ tab: "awaiting" })).toBe("pending");
    expect(tabFromQuery({})).toBe("pending");
  });
});
