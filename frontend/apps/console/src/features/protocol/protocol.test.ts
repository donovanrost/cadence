import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId, scid, spacecraftId } from "@/api/index.ts";
import {
  anomaliesPath,
  anomalyKinds,
  fetchAnomalies,
  fetchAnomalySummary,
  fetchOpenRefusals,
  type AnomalyKey,
} from "./api.ts";
import {
  causeWords,
  anomalyCraft,
  findingCrafts,
  findingHeadline,
  kindWords,
  refusalLines,
} from "./words.ts";

/** #1211: telemetry's protocol anomaly reads (ops.md "Protocol anomalies"), decoded and worded. */
afterEach(() => vi.unstubAllGlobals());
const answer = (body: unknown) =>
  vi.stubGlobal("fetch", () => Promise.resolve(new Response(JSON.stringify(body))));

const craft = (n: number, name: string | null = `EARENDIL-${String(n).padStart(3, "0")}`) => ({
  id: spacecraftId(`sc-${n}`),
  name,
  scid: scid(n),
});
const relay = { id: "ep-relay-3", label: "RELAY-3 downlink" };
const row = (o: Record<string, unknown> = {}) => ({
  id: "protocol_anomaly_1",
  kind: "relay_origin_unavailable",
  cause: "circuit_open",
  recorded_at: "2026-11-28T19:05:00.000000Z",
  evidence_id: "ev-1",
  spacecraft: craft(14),
  source_endpoint: relay,
  scid: 14,
  vcid: null,
  map_id: null,
  frame_seq: null,
  detail: {
    origin_endpoint_id: "ep-14",
    packets: 3,
    attempts: 0,
    waited_ms: 0,
    window_ms: 300_000,
    reason: "circuit_open",
    cause: "circuit_open",
  },
  ...o,
});
const key: AnomalyKey = {
  missionId: missionId("m-1"),
  kinds: ["relay_origin_unavailable", "scid_mismatch"],
  spacecraftId: spacecraftId("sc-14"),
  sourceEndpointId: null,
  from: "2026-11-28T00:00:00Z",
  to: null,
};

describe("the reads (#1211)", () => {
  it("asks for a page with its filters and cursor; no filter sends none", () => {
    const url = new URL(anomaliesPath(key, "c-2"), "http://x");
    expect(url.pathname).toBe("/missions/m-1/protocol-anomalies");
    expect(Object.fromEntries(url.searchParams)).toEqual({
      limit: "100",
      kind: "relay_origin_unavailable,scid_mismatch",
      spacecraft_id: "sc-14",
      from: "2026-11-28T00:00:00Z",
      cursor: "c-2",
    });
    const bare = { ...key, kinds: [], spacecraftId: null, from: null };
    expect(new URL(anomaliesPath(bare, null), "http://x").search).toBe("?limit=100");
  });

  it("reads a page; an unknown kind keeps its key, an anomaly about no craft reads", async () => {
    answer({
      data: {
        anomalies: [
          row(),
          row({ id: "a-2", kind: "brand_new_kind", cause: null, spacecraft: null, detail: {} }),
        ],
      },
      meta: { next_cursor: "c-2" },
    });
    const r = await fetchAnomalies(key, null, new AbortController().signal);
    if (!r.ok) throw new Error(r.error.kind);
    expect(r.value.next).toBe("c-2");
    const [refused, odd] = r.value.items;
    expect(refused?.detail.packets).toBe(3);
    if (!odd) throw new Error("no row");
    expect(kindWords(odd.kind)).toBe("Brand new kind");
    expect(anomalyCraft(odd.spacecraft)).toBe("No spacecraft");
  });

  it("reads the summary by finding and the open refusals", async () => {
    answer({
      data: {
        from: "2026-11-27T19:00:00Z",
        to: "2026-11-28T19:00:00Z",
        groups: [
          {
            kind: "relay_origin_unavailable",
            cause: "partition_not_running",
            anomalies: 4120,
            spacecraft_count: 40,
            spacecraft: Array.from({ length: 20 }, (_, i) => craft(i + 1)),
            source_endpoints: [relay],
            first_seen: "2026-11-28T19:05:00Z",
            last_seen: "2026-11-28T19:42:00Z",
          },
        ],
      },
    });
    const s = await fetchAnomalySummary({ missionId: missionId("m-1"), from: null, to: null });
    if (!s.ok) throw new Error(s.error.kind);
    const [finding] = s.value.groups;
    if (!finding) throw new Error("no finding");
    expect(findingHeadline(finding)).toBe(
      "Relayed packets refused · their partitions aren't running · 40 spacecraft · 11-28 19:05Z – 11-28 19:42Z",
    );
    expect(findingCrafts(finding)).toMatch(/^EARENDIL-001 \(SCID 1\), .* and 20 more$/);

    answer({
      data: {
        observed_at: "2026-11-28T19:45:00Z",
        window_s: 900,
        receipts: "degraded",
        truncated: false,
        refusals: [],
      },
    });
    const o = await fetchOpenRefusals(missionId("m-1"));
    expect(o.ok && o.value.receipts).toBe("degraded");
  });
});

describe("words (#1211)", () => {
  it("words every kind, none as its raw key", () => {
    for (const k of anomalyKinds) {
      expect(kindWords(k), k).not.toContain("_");
      expect(kindWords(k)[0], k).toBe(kindWords(k)[0]?.toUpperCase());
    }
  });

  it("words the known causes, and an unrecognized one honestly", () => {
    expect(causeWords("circuit_open")).toBe("Cadence had already stopped trying its partition");
    expect(causeWords("partition_not_running", true)).toBe("their partitions aren't running");
    expect(causeWords("partition_outcome_unknown")).toBe("its partition didn't answer in time");
    expect(causeWords("relay_handoff_expired")).toBe("the hand-off ran out of time");
    expect(causeWords("unknown")).toBe("the hand-off failed and Cadence didn't record why");
    // A cause the reader doesn't know decodes as unrecognized (knownText).
    expect(causeWords({ unrecognized: "disk_full" })).toBe(
      "refused for a reason Cadence doesn't recognize",
    );
    expect(causeWords(null)).toBeNull();
  });

  it("names a craft by name and SCID, dropping what isn't resolved, never an id", () => {
    expect(anomalyCraft(craft(21, "EARENDIL-014"))).toBe("EARENDIL-014 (SCID 21)");
    const id = spacecraftId("sc-9");
    expect(anomalyCraft({ id, name: null, scid: scid(9) })).toBe("Unknown spacecraft (SCID 9)");
    expect(anomalyCraft({ id, name: "EARENDIL-009", scid: null })).toBe("EARENDIL-009");
    expect(anomalyCraft({ id, name: null, scid: null })).toBe("A spacecraft Cadence can't name");
  });

  it("groups Now's open refusals by relay and cause, naming one craft and counting several", () => {
    const refused = (
      n: number,
      cause: "partition_not_running" | "circuit_open",
      since: string,
    ) => ({
      spacecraft: craft(n),
      relay,
      since,
      last_refused_at: since,
      refusals: 3,
      cause,
    });
    const lines = refusalLines([
      refused(1, "partition_not_running", "2026-11-28T19:10:00Z"),
      refused(2, "partition_not_running", "2026-11-28T19:05:00Z"),
      refused(3, "circuit_open", "2026-11-28T19:20:00Z"),
    ]);
    expect(lines.map((l) => l.text)).toEqual([
      "Telemetry from 2 spacecraft isn't getting through RELAY-3 downlink: their partitions aren't running (since 11-28 19:05Z).",
      "Telemetry from EARENDIL-003 (SCID 3) isn't getting through RELAY-3 downlink: Cadence had already stopped trying its partition (since 11-28 19:20Z).",
    ]);
  });
});
