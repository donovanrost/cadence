import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { contactState, contactStateWord } from "@/features/scheduling/index.ts";
import { passStatus } from "./gantt.ts";
import { passesPageReader } from "./passes-api.ts";
import { contactTrail } from "./trail.ts";

/**
 * A pass whose provider was archived (develop's provider_archive_reservations.ex writes
 * abandoned_by_archive): one such row must not fail GET /passes for Contacts, Now and the pass
 * pages, and a state this console doesn't know yet degrades its own row only (rule 3).
 */
const pass = (id: string, state: string) => ({
  id,
  kind: "contact",
  state,
  pass_phase: "scheduled",
  delivery_state: "pending",
  spacecraft_id: "spacecraft-earendil-003",
  spacecraft: { id: "spacecraft-earendil-003", name: "EARENDIL-003", scid: 3 },
  station: { ref: "brs", id: null, code: "BRS", name: "Brisbane" },
  antenna: null,
  starts_at: "2026-11-17T14:00:00Z",
  ends_at: "2026-11-17T14:10:00Z",
  uplink_capable: true,
  source: { provider: "p-1", provider_name: "Northlight", synthetic: false },
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  plan: null,
  attention: null,
});
const page = (...passes: unknown[]) => {
  const r = decode(passesPageReader, {
    from: "2026-11-17T00:00:00Z",
    to: "2026-11-18T00:00:00Z",
    counts: { total: 3, booked: 3, hand_started: 0, in_contact: 0, upcoming: 1, synthetic: 0 },
    passes,
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
};
const NOW = Date.parse("2026-11-17T12:00:00Z");

describe("a booking abandoned because its provider was archived", () => {
  it("reads with the rest of the page, as canceled because the provider was archived", () => {
    const read = page(
      pass("pass-1", "confirmed"),
      pass("pass-2", "abandoned_by_archive"),
      pass("pass-3", "pending"),
    );
    expect(read.passes.map((p) => p.id)).toEqual(["pass-1", "pass-2", "pass-3"]);
    expect(read.unshown).toEqual([]);
    const archived = read.passes[1];
    if (!archived) throw new Error("no archived pass");
    expect(contactStateWord[contactState(archived)]).toBe("Canceled: the provider was archived");
    // It has ended: the Gantt draws it canceled, never as an upcoming booking.
    expect(passStatus(archived, NOW)).toBe("canceled");
    const trail: readonly { label: string }[] = contactTrail(contactState(archived));
    expect(trail.map((s) => s.label)).toEqual(["Requested", "Canceled: the provider was archived"]);
  });

  it("degrades only its own row for a state this console doesn't know yet", () => {
    const read = page(pass("pass-1", "confirmed"), pass("pass-2", "superseded_by_provider"));
    expect(read.passes).toHaveLength(2);
    const strange = read.passes[1];
    if (!strange) throw new Error("no pass");
    expect(strange.state).toBe("unrecognized");
    expect(contactStateWord[contactState(strange)]).toBe("Unknown");
    expect(passStatus(strange, NOW)).toBe("problem");
  });
});
