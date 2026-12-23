import { flushPromises } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, ref } from "vue";
import {
  missionId,
  pointId as pointIdReader,
  spacecraftId as spacecraftIdReader,
} from "@/api/index.ts";
import { useSisterSparks } from "./useSisterSparks.ts";

vi.mock("@/live/index.ts", () => ({ useMissionInvalidation: () => undefined }));

afterEach(() => vi.unstubAllGlobals());

const ids = Array.from({ length: 12 }, (_, i) => spacecraftIdReader(`sc-${i + 1}`));

const bucket = (t: string, v: number) => ({
  t,
  t_end: t,
  min: v - 1,
  max: v + 1,
  last: v,
  mean: v,
  count: 1,
});

describe("the sister sparks (QA-2411, rule 7)", () => {
  it("twelve sisters make one request, not twelve, and each row gets its own line", async () => {
    const urls: string[] = [];
    vi.stubGlobal("fetch", (input: string) => {
      urls.push(String(input));
      return Promise.resolve(
        new Response(
          JSON.stringify({
            data: {
              point_id: "EPS.VBAT",
              from: "2026-11-08T00:00:00Z",
              to: "2026-11-08T06:00:00Z",
              bucket_width_ms: 900_000,
              series: ids.map((id, i) => ({
                spacecraft_id: id,
                resolution: "raw",
                // The last sister has no samples.
                buckets:
                  i === 11
                    ? []
                    : [
                        bucket("2026-11-08T01:00:00Z", 10 + i),
                        bucket("2026-11-08T02:00:00Z", 20 + i),
                      ],
              })),
            },
          }),
        ),
      );
    });

    const scope = effectScope();
    const sparks = scope.run(() =>
      useSisterSparks(ref(missionId("m-1")), ref(pointIdReader("EPS.VBAT")), ref(ids)),
    );
    if (!sparks) throw new Error("no scope");
    await flushPromises();

    expect(urls).toHaveLength(1);
    const url = new URL(urls[0] ?? "", "http://x");
    expect(url.pathname).toContain("/telemetry/points/EPS.VBAT/histories");
    expect(url.searchParams.get("spacecraft_ids")?.split(",")).toHaveLength(12);
    expect(urls.filter((u) => /\/history\?/.test(u))).toHaveLength(0);

    expect(sparks.points.value.size).toBe(11);
    expect(sparks.points.value.get(ids[0] as never)).toMatch(/^0\.0,/);
    expect(sparks.points.value.has(ids[11] as never)).toBe(false);
    scope.stop();
  });

  it("asks nothing without a point or without sisters", async () => {
    const urls: string[] = [];
    vi.stubGlobal("fetch", (input: string) => {
      urls.push(String(input));
      return Promise.resolve(new Response("{}"));
    });
    const scope = effectScope();
    scope.run(() => {
      useSisterSparks(ref(missionId("m-1")), ref(null), ref(ids));
      useSisterSparks(ref(missionId("m-1")), ref(pointIdReader("EPS.VBAT")), ref([]));
    });
    await flushPromises();
    expect(urls).toEqual([]);
    scope.stop();
  });
});
