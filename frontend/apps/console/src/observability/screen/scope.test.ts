import { describe, expect, it } from "vite-plus/test";
import { failureOf } from "./scope.ts";

describe("failureOf", () => {
  it("carries the real status of forbidden and not-found reads (BUG-AU2-5)", () => {
    expect(failureOf({ kind: "forbidden", code: "forbidden", message: "No." })).toEqual({
      kind: "forbidden",
      status: 403,
    });
    expect(failureOf({ kind: "not_found", code: "not_found", message: "Gone." })).toEqual({
      kind: "not_found",
      status: 404,
    });
  });

  it("keeps the status an unavailable read carries and zero where there is no single one", () => {
    expect(failureOf({ kind: "unavailable", status: 503, message: "Down." }).status).toBe(503);
    expect(failureOf({ kind: "malformed", message: "x" }).status).toBe(0);
  });
});
