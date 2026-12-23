import { describe, expect, it } from "vite-plus/test";
import { TAKEOVER_SLOT_CLASS } from "./takeover-slot.ts";

describe("the takeover header slot holds its place before its header teleports in (QA-MS303)", () => {
  it("is a box with a reserved height, never `display: contents`", () => {
    expect(TAKEOVER_SLOT_CLASS).not.toContain("contents");
    expect(TAKEOVER_SLOT_CLASS).toMatch(/min-h-\[5\d px\]|min-h-\[5\dpx\]/);
    expect(TAKEOVER_SLOT_CLASS).toContain("flex-none");
  });
  it("reserves the phone's wrapped row as well as the desktop row", () => {
    expect(TAKEOVER_SLOT_CLASS).toMatch(/min-h-\[52px\]/);
    expect(TAKEOVER_SLOT_CLASS).toMatch(/max-md:min-h-\[54px\]/);
  });
});
