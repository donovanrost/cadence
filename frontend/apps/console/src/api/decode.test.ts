import { describe, expect, it, vi } from "vite-plus/test";
import {
  array,
  capped,
  cut,
  omittedOf,
  DecodeError,
  decode,
  isKnown,
  known,
  knownText,
  vocabularyText,
  nullable,
  object,
  oneOf,
  optional,
  string,
  timestamp,
  token,
  variant,
  literal,
} from "./decode.ts";
import { sessionReader } from "./session.ts";

describe("readers", () => {
  it("reports the JSON path of the first violation", () => {
    const read = object({ items: array(object({ id: token })) });
    const result = decode(read, { items: [{ id: "a" }, { id: " b" }] });
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.error.path).toBe("items[1].id");
  });

  it("distinguishes null from absence", () => {
    expect(nullable(string)(null)).toBeNull();
    expect(() => nullable(string)(undefined)).toThrow(DecodeError);
    expect(optional(string)(undefined)).toBeUndefined();
    expect(() => optional(string)(null)).toThrow(DecodeError);
  });

  it("enforces array bounds and closed sets", () => {
    expect(() => array(string, 1)(["a", "b"])).toThrow(DecodeError);
    expect(() => oneOf(["a", "b"])("c")).toThrow(DecodeError);
  });

  it("reads a growing vocabulary as its union, with new values as 'unrecognized'", () => {
    const state = known(["active", "closed"]);
    expect(state("closed")).toBe("closed");
    expect(state("archived")).toBe("unrecognized");
    expect(() => state(3)).toThrow(DecodeError);
  });

  it("knownText keeps a new value's raw text and can't widen back to string", () => {
    const state = knownText(["active", "closed"]);
    expect(state("archived")).toEqual({ unrecognized: "archived" });
    const words = { active: "Active", closed: "Closed" } as const;
    expect(vocabularyText(state("closed"), words)).toBe("Closed");
    expect(vocabularyText(state("archived"), words)).toBe("archived");
    const value = state("closed");
    expect(isKnown(value) ? value : null).toBe("closed");
    // A misspelled literal is a compile error, not a silent false (the point of the object form).
    // @ts-expect-error TS2367: no overlap between the vocabulary and "clossed"
    expect(value === "clossed").toBe(false);
  });

  it("reports each unrecognized value once per field, and keeps the type closed", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const state = known(["active", "closed"]);
    const read: "active" | "closed" | "unrecognized" = state("archived", "plans[0].state");
    expect(read).toBe("unrecognized");
    state("archived", "plans[0].state");
    state("paused", "plans[0].state");
    expect(warn).toHaveBeenCalledTimes(2);
    warn.mockRestore();
  });

  it("dispatches discriminated unions on the tag", () => {
    const read = variant("status", {
      done: object({ status: literal("done"), at: string }),
      pending: object({ status: literal("pending") }),
    });
    expect(read({ status: "done", at: "x" })).toEqual({ status: "done", at: "x" });
    expect(() => read({ status: "other" })).toThrow(DecodeError);
  });
});

describe("session contract", () => {
  const valid = {
    user: { id: "user_1", email: "a@example.com", display_name: null },
    current_organization_id: "org_1",
    admin_mode: false,
    platform_admin_eligible: false,
    capabilities: ["organization_operate"],
    organizations: [
      {
        id: "org_1",
        slug: "reflect-orbital",
        name: "Reflect Orbital",
        role: "member",
        capabilities: [],
        missions: [{ id: "mission_1", slug: "earendil", name: "Earendil" }],
      },
    ],
    csrf_token: "token",
    socket: { path: "/socket" },
    unread_notices_count: 1,
  };

  it("accepts the documented shape", () => {
    expect(decode(sessionReader, valid).ok).toBe(true);
  });

  it("rejects a mission without a slug", () => {
    const broken = {
      ...valid,
      organizations: [{ ...valid.organizations[0], missions: [{ id: "m", name: "x" }] }],
    };
    const result = decode(sessionReader, broken);
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.error.path).toBe("organizations[0].missions[0].slug");
  });
});

describe("timestamp", () => {
  it("reads a time with a Z or an offset, and keeps the text", () => {
    expect(timestamp("2026-10-23T02:41:17Z")).toBe("2026-10-23T02:41:17Z");
    expect(timestamp("2026-10-23T02:41:17.250+02:00")).toBe("2026-10-23T02:41:17.250+02:00");
  });

  it("refuses a time with no offset, a bare day and loose text (QA-2502)", () => {
    for (const text of [
      "2026-10-23T02:41:17",
      "2026-10-23 02:41:17",
      "2026-10-23",
      "2026",
      "1",
      "",
    ])
      expect(() => timestamp(text, "at")).toThrow(DecodeError);
    expect(() => timestamp("2026-13-45T99:99:99Z")).toThrow(DecodeError);
  });
});

describe("capped", () => {
  it("reads the first items and leaves the rest out instead of failing", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const read = capped(string, 3, "Things");
    expect(read(["a", "b", "c", "d", "e"])).toEqual(["a", "b", "c"]);
    expect(warn).toHaveBeenCalledTimes(1);
    expect(() => read("a")).toThrow(DecodeError);
    warn.mockRestore();
  });
});

describe("cut", () => {
  it("reads the first items and keeps the count of the rest for the screen", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const read = cut(string, 3, "Things");
    const list = read(["a", "b", "c", "d", "e"]);
    expect(list).toEqual(["a", "b", "c"]);
    expect(omittedOf(list)).toBe(2);
    expect(warn).toHaveBeenCalledTimes(1);
    expect(() => read("a")).toThrow(DecodeError);
    warn.mockRestore();
  });

  it("reads a list within its cap as a plain list that omits nothing", () => {
    const list = cut(string, 3, "Things")(["a", "b", "c"]);
    expect(list).toEqual(["a", "b", "c"]);
    expect(omittedOf(list)).toBe(0);
    expect(omittedOf(["x"])).toBe(0);
  });

  it("still fails on an item that does not read, within the cap", () => {
    expect(() => cut(string, 3, "Things")(["a", 1])).toThrow(DecodeError);
  });
});
