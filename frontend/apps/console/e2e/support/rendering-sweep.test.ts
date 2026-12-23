import { describe, expect, it } from "vite-plus/test";
import {
  applyKnown,
  findInText,
  SWEEP_PATTERNS,
  type KnownRendering,
  type SweepHit,
} from "./rendering-sweep.ts";

const names = (text: string) => findInText(text, "text").map((hit) => hit.pattern);

describe("renderingSweep matcher: leaked values", () => {
  it.each<[string, string[]]>([
    ["Bytes: [object Object] B", ["object-object"]],
    ["Owner: undefined", ["undefined"]],
    ["UNDEFINED · PASS", ["undefined"]],
    ["Source NULL · PROVIDER BOOKING", ["null"]],
    ["(null)", ["null"]],
    ["value=null,", ["null"]],
    ["NaN-NaN-NaN NaN:NaN:NaNZ", Array(6).fill("nan")],
    ["T+NaN:NaN:NaN", ["nan", "nan", "nan"]],
    ["NaNs", ["nan"]],
    ["null B", ["null"]],
    ["Invalid Date", ["invalid-date"]],
    ["Infinity", ["infinity"]],
    ["-Infinity", ["infinity"]],
    ["Infinityh", ["infinity"]],
    ["1970-01-01 00:00:00Z", ["epoch"]],
    ["T+20749d 02:41:17", ["epoch-countdown"]],
    ["T−20749d", ["epoch-countdown"]],
    ["undefined NaN undefined", ["undefined", "undefined", "nan"]],
    [
      "The server sent data this console does not understand (data.events[0].refs.subject.id: expected string).",
      ["decode-failure"],
    ],
  ])("finds %j", (text, expected) => {
    expect(names(text).toSorted((a, b) => a.localeCompare(b))).toEqual(
      expected.toSorted((a, b) => a.localeCompare(b)),
    );
  });

  it("covers every artifact AU4b recorded by name", () => {
    for (const artifact of ["NaN-NaN", "T+NaN", "1970-01-01", "T+20749d"]) {
      expect(names(`at ${artifact} now`).length, artifact).toBeGreaterThan(0);
    }
  });
});

describe("renderingSweep matcher: legitimate text is left alone", () => {
  it.each([
    "Nanette and Nana joined the pass",
    "Nullarbor ground station",
    "The nullable field is optional",
    "Undefined behaviour is not a thing here",
    "Infinite loop",
    "Infinitydrive",
    "snan, nano, banana",
    "NaNoWriMo",
    "T+00:12:03",
    "T−00:12:03",
    "T+12d 04:00:00",
    "T+365d",
    "Epoch 1970-02-01 and 2026-01-01",
    "1970-01-012",
    "11970-01-01",
    "foo.undefined and foo.null and snake_null and null_state",
    "state-null and null-island",
    "an object [object] and Object Object",
    "Date invalid",
    "Min 0 max 100, 99.9%",
  ])("ignores %j", (text) => {
    expect(names(text)).toEqual([]);
  });

  it("anchors the countdown to a T so a plain duration does not match", () => {
    expect(names("Ran for 20749d")).toEqual([]);
  });
});

describe("renderingSweep matcher: snippets and the pattern table", () => {
  it("quotes the match with its context", () => {
    const [hit] = findInText("Pass over the horizon for NaN minutes today", "title");
    expect(hit).toEqual({
      pattern: "nan",
      surface: "title",
      snippet: "ss over the horizon for NaN minutes today",
    });
  });

  it("has unique pattern names that compile", () => {
    const seen = new Set(SWEEP_PATTERNS.map((pattern) => pattern.name));
    expect(seen.size).toBe(SWEEP_PATTERNS.length);
    for (const pattern of SWEEP_PATTERNS) expect(() => new RegExp(pattern.source)).not.toThrow();
  });
});

describe("applyKnown", () => {
  const hit = (pattern: string, snippet: string): SweepHit => ({
    pattern,
    surface: "text",
    snippet,
  });
  const entry: KnownRendering = {
    finding: "QA-9999",
    file: "x.e2e.ts",
    title: "t",
    pattern: "null",
    contains: "PROVIDER",
  };

  it("covers a hit the entry names and passes the rest through", () => {
    const covered = hit("null", "NULL · PROVIDER BOOKING");
    const other = hit("nan", "NaN");
    expect(applyKnown([covered, other], [entry])).toEqual({ unexpected: [other], stale: [] });
  });

  it("calls an entry stale when the product no longer shows it", () => {
    expect(applyKnown([hit("null", "somewhere else")], [entry])).toEqual({
      unexpected: [hit("null", "somewhere else")],
      stale: [entry],
    });
    expect(applyKnown([], [entry]).stale).toEqual([entry]);
  });
});
