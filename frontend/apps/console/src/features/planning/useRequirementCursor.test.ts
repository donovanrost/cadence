import { describe, expect, it } from "vite-plus/test";
import { useRequirementCursor } from "./useRequirementCursor.ts";

describe("the requirements cursor stack (R103)", () => {
  it("starts on the first page, with no Newer", () => {
    const c = useRequirementCursor();
    expect(c.after.value).toBeNull();
    expect(c.hasNewer.value).toBe(false);
  });

  it("goes Older by the page's cursor and Newer back to where it came from", () => {
    const c = useRequirementCursor();
    c.older("a");
    c.older("b");
    expect(c.after.value).toBe("b");
    expect(c.hasNewer.value).toBe(true);
    c.newer();
    expect(c.after.value).toBe("a");
    c.newer();
    expect(c.after.value).toBeNull();
    c.newer();
    expect(c.after.value).toBeNull();
  });

  it("goes back to the first page on reset", () => {
    const c = useRequirementCursor();
    c.older("a");
    c.reset();
    expect(c.after.value).toBeNull();
    expect(c.hasNewer.value).toBe(false);
  });
});
