import { decoders as d, spacecraftId as spacecraftIdReader } from "@/api/index.ts";
import { fleetEnvelope, layoutRow } from "./api.ts";

/**
 * The opt-in `fleet` push (docs/apogee/api/realtime.md, "Event fleet"): the mission's envelope and
 * the compact layout rows, never row bodies (R50a). A snapshot (seq 1) lists every spacecraft; a
 * delta lists those that changed, plus a `heard` map (last_received_at only) and `removed` ids.
 * `applyFleetPush` checks the stream; the roster patches the layout by id and re-reads the page
 * when a state moved (`roster-patch.ts`). Pure logic here; the subscription lifecycle lives with
 * the owner.
 */

const heardMap: d.Reader<Readonly<Record<string, string>>> = (value, path = "") => {
  if (value === null || typeof value !== "object" || Array.isArray(value))
    throw new d.DecodeError(path, "object of id → timestamp");
  const out: Record<string, string> = {};
  for (const [id, at] of Object.entries(value)) out[id] = d.timestamp(at, `${path}.${id}`);
  return out;
};

export const fleetPushReader = d.object({
  ...fleetEnvelope,
  seq: d.integer,
  full: d.boolean,
  layout: d.cut(layoutRow, 20_000, "Fleet push layout"),
  heard: heardMap,
  removed: d.cut(spacecraftIdReader, 20_000, "Fleet push removed"),
});
export type FleetPush = d.Decoded<typeof fleetPushReader>;

export type ApplyResult = { ok: true; seq: number } | { ok: false; reason: "gap" | "inconsistent" };

/**
 * Checks a push against the last `seq` seen (0 before any). A seq gap, or counts that don't
 * partition the total, asks the owner to resubscribe. What the push changes is `roster-patch.ts`.
 */
export function applyFleetPush(lastSeq: number, push: FleetPush): ApplyResult {
  const c = push.counts;
  if (c.critical + c.caution + c.stale + c.nominal + c.never_heard !== c.total)
    return { ok: false, reason: "inconsistent" };
  if (push.full) return { ok: true, seq: push.seq };
  if (lastSeq === 0 || push.seq !== lastSeq + 1) return { ok: false, reason: "gap" };
  return { ok: true, seq: push.seq };
}
