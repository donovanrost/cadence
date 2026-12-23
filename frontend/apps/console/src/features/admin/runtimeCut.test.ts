import { describe, expect, it, vi } from "vite-plus/test";
import { decoders as d } from "@/api";
import { omittedOf } from "@/api/decode.ts";
import { runtimePage } from "./api.ts";

const row = (n: number) => ({
  organization: { id: "0193a000-0000-7000-8000-000000000001", name: "Org", slug: "org" },
  mission: {
    id: `0193a000-0000-7000-8000-${String(n).padStart(12, "0")}`,
    name: `M${n}`,
    slug: `m${n}`,
  },
  runtime: null,
  telemetry_last_received_at: null,
  technical: [],
});

describe("the runtime page past its cap", () => {
  it("is ready with the first missions and says how many were left out", () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const missions = Array.from({ length: 5_001 }, (_, n) => row(n));
    const r = d.decode(runtimePage, { observed_at: "2026-12-19T00:00:00Z", missions });
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.missions).toHaveLength(5_000);
      expect(omittedOf(r.value.missions)).toBe(1);
    }
    warn.mockRestore();
  });
});
