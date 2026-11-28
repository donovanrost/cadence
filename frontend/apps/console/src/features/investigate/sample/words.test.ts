import { describe, expect, it } from "vite-plus/test";
import { sampleOf, statusOnly } from "./fixtures.ts";
import {
  cameInThrough,
  laterBy,
  originLine,
  realmLine,
  sampleRows,
  sampleTime,
  statusView,
  technicalRows,
} from "./words.ts";

const today = "2026-11-08";
const rows = (...a: Parameters<typeof sampleOf>) =>
  sampleRows(sampleOf(...a), today).map((r) => [r.label, r.value]);

describe("ux U80: the Sample aside's rows", () => {
  it("lists Value, Raw, Quality, Generated, Received, Packet, Record, Came in through, in order", () => {
    expect(rows()).toEqual([
      ["Value", "28.1 V"],
      ["Raw", "0x1F40"],
      ["Quality", "Good"],
      ["Generated", "02:08:11.204Z"],
      ["Received", "02:08:12.880Z · 1.7 s later"],
      ["Packet", "HK_EPS v4"],
      ["Record", "The record Cadence uses"],
      ["Came in through", "Fairbanks · binding Earendil telemetry v3"],
    ]);
  });

  it("puts the date in front of a time that isn't today (§4)", () => {
    expect(sampleTime("2026-11-07T23:59:59.5Z", today)).toBe("11-07 23:59:59.500Z");
  });

  it("says how much later it arrived, and nothing when that isn't later", () => {
    const g = "2026-11-08T02:00:00Z";
    expect(laterBy(g, "2026-11-08T02:00:00.001Z")).toBe("1 ms later");
    expect(laterBy(g, "2026-11-08T02:00:00.040Z")).toBe("40 ms later");
    expect(laterBy(g, "2026-11-08T02:00:00.999Z")).toBe("999 ms later");
    expect(laterBy(g, "2026-11-08T02:00:01Z")).toBe("1.0 s later");
    expect(laterBy(g, "2026-11-08T02:00:01.700Z")).toBe("1.7 s later");
    expect(laterBy(g, "2026-11-08T02:00:59.949Z")).toBe("59.9 s later");
    expect(laterBy(g, "2026-11-08T02:00:59.950Z")).toBe("1 min later");
    expect(laterBy(g, "2026-11-08T02:03:10Z")).toBe("3 min later");
    expect(laterBy(g, "2026-11-08T02:59:29.999Z")).toBe("59 min later");
    expect(laterBy(g, "2026-11-08T02:59:30Z")).toBe("1 h later");
    expect(laterBy(g, "2026-11-08T04:10:00Z")).toBe("2 h later");
    // A gap that rounds to 0 ms isn't later: no suffix, never "0 ms" or "0.0 s" (U80).
    expect(laterBy(g, g)).toBeNull();
    expect(laterBy(g, "2026-11-08T02:00:00.0004Z")).toBeNull();
    expect(laterBy(g, "2026-11-08T01:59:59.960Z")).toBeNull();
    expect(rows({ receipt_time: g, generation_time: g }).find(([k]) => k === "Received")?.[1]).toBe(
      "02:00:00.000Z",
    );
    expect(laterBy(null, g)).toBeNull();
    expect(rows({ generation_time: null }).map(([k]) => k)).not.toContain("Generated");
  });

  it("gives each value state ux's words, with no text when it's too large", () => {
    const value = (state: string, text: string | null) =>
      rows({ engineering_value: { state, text, format: null } })[0]?.[1];
    expect(value("not_recorded", null)).toBe("Not recorded");
    expect(value("unsupported", null)).toBe("Can't be shown for this point type");
    expect(value("limited", null)).toBe("Too large to show here");
    expect(value("ready", null)).toBe("—");
    expect(value("redacted", null)).toBe("Can't be shown here");
    expect(value("redacted", "28.1")).toBe("28.1");
  });

  it("marks Suspect and Bad quality and a conflicting record", () => {
    const r = rows({ quality: "bad" }, {}, { validity_state: "conflict" });
    expect(r).toContainEqual(["Quality", "▲ Bad"]);
    expect(r).toContainEqual(["Record", "▲ Conflicts with another record for this time"]);
  });

  it("has no Record row without a validity state, and advisory reads as kept for reference", () => {
    expect(rows({}, {}, { validity_state: null }).map(([k]) => k)).not.toContain("Record");
    expect(rows({}, {}, { validity_state: "advisory" })).toContainEqual([
      "Record",
      "Kept for reference: not the record Cadence uses",
    ]);
  });

  it("never shows an id for a missing name (U25)", () => {
    const s = (src: Record<string, unknown>) => sampleOf({}, src).source;
    expect(cameInThrough(s({ endpoint_label: null }))).toBe("binding Earendil telemetry v3");
    expect(cameInThrough(s({ binding_label: null }))).toBe("Fairbanks");
    expect(cameInThrough(s({ endpoint_label: null, binding_label: null }))).toBe("Ground history");
    expect(
      cameInThrough(s({ endpoint_label: null, binding_label: null, data_source_name: null })),
    ).toBeNull();
    expect(rows({}, {}, { packet_definition_name: null })).toContainEqual([
      "Packet",
      "An unnamed packet definition v4",
    ]);
    expect(rows().flat().join(" ")).not.toMatch(/\b(b-1|ep-1|ds-1|pd-1|s-1)\b/);
  });

  it("names the realm only when it isn't flight", () => {
    const realm = (src: Record<string, unknown>) => realmLine(sampleOf({}, src).source);
    expect(realm({})).toBeNull();
    expect(realm({ realm: "replay", replay_run_id: "r-14", replay_run_label: "14" })).toBe(
      "Replay · run 14",
    );
    expect(realm({ realm: "rehearsal" })).toBe("Rehearsal");
    expect(realm({ realm: "simulation" })).toBe("Simulation");
  });
});

describe("where the sample's packet came from (#1078 E1a, #1189 decided)", () => {
  const relayed = {
    origin: {
      v: 1,
      kind: "relayed",
      source_endpoint_id: "ep-relay-3",
      scid: 21,
      vcid: 3,
      map_id: null,
      apid: 42,
      relay: { via_source_endpoint_id: "ep-relay-3", via_scid: 7 },
    },
    origin_reason: null,
  };
  const craft = "EARENDIL-014 (SCID 21)";

  it("a relayed sample names the relay it arrived through and its origin craft", () => {
    const s = sampleOf(relayed, { endpoint_label: "RELAY-3 downlink" });
    expect(originLine(s, craft)).toBe(
      "Relayed via RELAY-3 downlink · origin EARENDIL-014 (SCID 21)",
    );
    expect(sampleRows(s, today, craft).at(-1)).toMatchObject({ label: "Origin" });
    // An unnamed relay is said, never its id; without the page's craft, the origin's SCID.
    expect(originLine(sampleOf(relayed, { endpoint_label: null }), null)).toBe(
      "Relayed via a relay Cadence can't name · origin SCID 21",
    );
  });

  it("a direct sample needs no Origin row", () => {
    expect(originLine(sampleOf(), craft)).toBeNull();
    expect(rows().map(([label]) => label)).not.toContain("Origin");
  });

  it("no origin says why, never a guess", () => {
    const why = (origin_reason: string) =>
      originLine(sampleOf({ origin: null, origin_reason }), craft);
    expect(why("packet_not_archived")).toBe("Not known: its packet is no longer in the archive");
    expect(why("origin_not_recorded")).toBe(
      "Not recorded: its packet was archived before origins were kept",
    );
    expect(why("timer_triggered")).toBe("None: a timer produced this value, not a packet");
    expect(why("archive_unavailable")).toBe(
      "Not known: Cadence couldn't read the archive just now",
    );
    expect(why("moon_bounce")).toBe("Not known (moon bounce)");
  });

  it("Technical details carry the relay's endpoint id and where in the frame it was", () => {
    const t = technicalRows(sampleOf(relayed)).map((r) => [r.label, r.value]);
    expect(t).toContainEqual(["Relay endpoint id", "ep-relay-3"]);
    expect(t).toContainEqual(["Packet origin", "SCID 21 · VC 3 · APID 42"]);
  });
});

describe("ux U80: statuses instead of rows", () => {
  it("says what each status means, with its action", () => {
    const v = (s: string) => statusView(statusOnly(s).status, "02:08:11Z");
    expect(v("not_found")).toEqual({
      line: "Cadence couldn't find this sample in the history store.",
      action: null,
    });
    expect(v("ambiguous")?.line).toBe(
      "More than one sample matches 02:08:11Z, so Cadence can't tell which one this is.",
    );
    expect(v("ambiguous")?.action).toBe("show-at");
    expect(v("timeout")?.action).toBe("retry");
    expect(v("unavailable")?.action).toBe("retry");
    expect(v("unsupported")?.line).toBe("This data source can't look up a single sample.");
  });
});
