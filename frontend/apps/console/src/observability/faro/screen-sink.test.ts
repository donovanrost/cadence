import { describe, expect, it } from "vite-plus/test";
import { failureOf } from "../screen/scope.ts";
import { remoteFailed } from "./screen-sink.ts";

describe("remote_failed", () => {
  it("carries 403 for a forbidden read and 404 for a not-found read", () => {
    const events: Array<{ name: string; attributes: unknown }> = [];
    const api = {
      pushEvent: (name: string, attributes?: unknown) => {
        events.push({ name, attributes });
      },
    };
    remoteFailed(api, {
      label: "ConfigurationScreen",
      ...failureOf({ kind: "forbidden", code: "forbidden", message: "No." }),
    });
    remoteFailed(api, {
      label: "PassTechnical",
      ...failureOf({ kind: "not_found", code: "not_found", message: "Gone." }),
    });
    expect(events).toEqual([
      {
        name: "remote_failed",
        attributes: { label: "ConfigurationScreen", kind: "forbidden", status: "403" },
      },
      {
        name: "remote_failed",
        attributes: { label: "PassTechnical", kind: "not_found", status: "404" },
      },
    ]);
  });
});
