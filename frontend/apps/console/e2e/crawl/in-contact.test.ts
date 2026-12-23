import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { describe, expect, it } from "vite-plus/test";
import { readInContact, streamingAt } from "./in-contact.ts";

const pass = {
  spacecraft_id: "spacecraft-earendil-004",
  starts_at: "2026-12-20T12:00:00Z",
  ends_at: "2026-12-20T12:04:00Z",
};

describe("the craft in contact", () => {
  it("is streaming between the pass's start and its end", () => {
    expect(streamingAt(pass, Date.parse("2026-12-20T11:59:59Z"))).toBe(false);
    expect(streamingAt(pass, Date.parse("2026-12-20T12:02:00Z"))).toBe(true);
    expect(streamingAt(pass, Date.parse("2026-12-20T12:04:00Z"))).toBe(false);
  });

  it("reads the file run.sh wrote, and says what to do when it is missing or wrong", () => {
    const dir = mkdtempSync(join(tmpdir(), "in-contact-"));
    const file = join(dir, "in-contact.json");
    expect(() => readInContact(file)).toThrow(/run the crawl with run.sh/);
    writeFileSync(file, JSON.stringify({ spacecraft_id: "x" }));
    expect(() => readInContact(file)).toThrow(/does not name a spacecraft and a pass/);
    writeFileSync(file, JSON.stringify(pass));
    expect(readInContact(file)).toEqual(pass);
  });
});
