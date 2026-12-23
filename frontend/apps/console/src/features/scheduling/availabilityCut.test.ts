import { mount, RouterLinkStub } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decoders as d, missionId } from "@/api";
import type { RemoteState } from "@/api";
import ReplanLanding from "@/features/replan/ReplanLanding.vue";
import { availabilityReader, type Availability } from "./api/availability.ts";
import AvailabilityNote from "./AvailabilityNote.vue";
import { availabilityCutText } from "./availabilityCut.ts";

// QA-2416 (R133): the station-availability read is cut at 500 stations and 500 windows each, and
// the server bounds neither; the bands and the "no station is down" words say when it was cut.
afterEach(() => vi.unstubAllGlobals());
const at = "2026-12-18T09:00:00Z";
const window = (i: number) => ({
  id: `w-${i}`,
  ground_station_id: "gs-1",
  kind: "outage",
  from: at,
  to: null,
  eta: null,
  source: "provider",
  reported_at: null,
  reason: null,
  cleared_at: null,
});
const station = (id: string, windows: unknown[]) => ({
  ground_station_id: id,
  state: "up",
  since: null,
  eta: null,
  basis: null,
  windows,
});
const cutStations: Availability = availabilityReader({
  at,
  stations: Array.from({ length: 503 }, (_, i) => station(`gs-${i}`, [])),
});
const cutWindows: Availability = availabilityReader({
  at,
  stations: [
    station(
      "gs-1",
      Array.from({ length: 502 }, (_, i) => window(i)),
    ),
  ],
});
const ready = (value: Availability): RemoteState<Availability> => ({
  status: "ready",
  value,
  receivedAt: new Date(),
});

describe("a station-availability read the reader cut", () => {
  it("words the stations left out, and the stations with windows left out", () => {
    expect(d.omittedOf(cutStations.stations)).toBe(3);
    expect(availabilityCutText(cutStations)).toBe(
      "Station status covers the first 500 of 503 stations.",
    );
    expect(availabilityCutText(cutWindows)).toBe(
      "Station status covers 1 station with only part of their windows.",
    );
  });

  it("says nothing when the whole read was listed", () => {
    expect(
      availabilityCutText(availabilityReader({ at, stations: [station("gs-1", [])] })),
    ).toBeNull();
  });

  it("draws the line, and only for a cut read", () => {
    const cut = mount(AvailabilityNote, { props: { availability: ready(cutStations) } });
    expect(cut.text()).toBe("Station status covers the first 500 of 503 stations.");
    const loading = mount(AvailabilityNote, { props: { availability: { status: "loading" } } });
    expect(loading.text()).toBe("");
  });

  it("is on the re-plan landing, beside 'no station is down'", () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response("{}", { status: 404 })),
    );
    const w = mount(ReplanLanding, {
      props: { missionId: missionId("m1"), availability: ready(cutStations) },
      global: { stubs: { RouterLink: RouterLinkStub } },
    });
    expect(w.text()).toContain("Station status covers the first 500 of 503 stations.");
  });
});
