import { decoders, type SpacecraftId } from "@/api/index.ts";
import type { FleetLayout, FleetLayoutRow, FleetPage } from "./api.ts";
import type { FleetPush } from "./live.ts";

const { omittedOf, withOmitted } = decoders;

/**
 * What a `fleet` push changes in what the roster holds (R50c, design section 6). The layout is
 * patched by spacecraft id; the page keeps its rows (the push has no bodies) and takes the
 * envelope, the receipts in `heard` and the contact flag. A state that moved changes a row's place
 * in the worst-first order, so `material` asks the owner to read the page again.
 */

export type LayoutPatch = Readonly<{ layout: FleetLayout; material: boolean }>;

const same = (a: FleetLayoutRow, b: FleetLayoutRow) =>
  a.state === b.state &&
  a.in_contact === b.in_contact &&
  a.plane === b.plane &&
  a.slot === b.slot &&
  a.phase_deg === b.phase_deg &&
  a.name === b.name &&
  a.profile_id === b.profile_id &&
  sameWorst(a.worst_point, b.worst_point);

/**
 * `last_received_at` is left out on purpose: a receipt is pushed as `heard` and the roster keeps
 * it beside the rows, so a receipt does not copy the layout (QA-2404).
 */
function sameWorst(a: FleetLayoutRow["worst_point"], b: FleetLayoutRow["worst_point"]): boolean {
  if (a === null || b === null) return a === b;
  return (
    a.point_name === b.point_name && a.source === b.source && a.evaluated_at === b.evaluated_at
  );
}

/** Row position by id, kept per rows array so a push finds its rows without indexing the fleet. */
const positions = new WeakMap<readonly FleetLayoutRow[], Map<string, number>>();
function positionsOf(rows: readonly FleetLayoutRow[]): Map<string, number> {
  let held = positions.get(rows);
  if (held === undefined) {
    held = new Map(rows.map((row, at) => [row.id, at]));
    positions.set(rows, held);
  }
  return held;
}

/**
 * A snapshot (`full`) replaces every row; a delta replaces the rows it lists, adds the ones the
 * layout has not seen and drops `removed`. `material`: a state moved, or a spacecraft came or went.
 * A row the push leaves as it was keeps its object, and a push that changes no row (a heartbeat,
 * the receipts) keeps the `rows` array itself, so what is derived from the rows (the matrix, the
 * constellation) is not derived again (QA-2404). A delta costs the rows it lists, not the fleet.
 */
export function patchLayout(layout: FleetLayout, push: FleetPush): LayoutPatch {
  const held = positionsOf(layout.rows);
  const observed_at = push.observed_at;
  if (push.full) {
    const rows = push.layout.map((row) => {
      const at = held.get(row.id);
      const before = at === undefined ? undefined : layout.rows[at];
      return before !== undefined && same(before, row) ? before : row;
    });
    const material =
      rows.length !== layout.rows.length ||
      push.layout.some((row) => {
        const at = held.get(row.id);
        return at === undefined || layout.rows[at]?.state !== row.state;
      });
    const unchanged =
      rows.length === layout.rows.length &&
      omittedOf(push.layout) === omittedOf(layout.rows) &&
      rows.every((r, i) => r === layout.rows[i]);
    // The snapshot is the whole fleet as the server sent it: its own cut is the layout's.
    return {
      layout: {
        observed_at,
        rows: unchanged ? layout.rows : withOmitted(rows, omittedOf(push.layout)),
      },
      material,
    };
  }
  let next: FleetLayoutRow[] | null = null;
  let grown = false;
  let material = false;
  for (const row of push.layout) {
    const at = held.get(row.id);
    const before = at === undefined ? undefined : layout.rows[at];
    if (at === undefined || before === undefined) {
      material = true;
      grown = true;
      (next ??= layout.rows.slice()).push(row);
      continue;
    }
    if (before.state !== row.state) material = true;
    if (!same(before, row)) (next ??= layout.rows.slice())[at] = row;
  }
  const gone = new Set(push.removed.filter((id) => held.has(id)));
  if (gone.size > 0) {
    material = true;
    next = (next ?? layout.rows).filter((row) => !gone.has(row.id));
    grown = true;
  }
  if (next === null) return { layout: { observed_at, rows: layout.rows }, material };
  // A row replaced in place leaves every position as it was.
  if (!grown) positions.set(next, held);
  // A delta adds to the rows held: the rows the read left out stay left out.
  return { layout: { observed_at, rows: withOmitted(next, omittedOf(layout.rows)) }, material };
}

/** The envelope of the push, its receipts and contact flags on the rows the page holds. */
export function patchPage(page: FleetPage, push: FleetPush): FleetPage {
  const contact = new Map<SpacecraftId, boolean | null>(
    push.layout.map((row) => [row.id, row.in_contact]),
  );
  const rows = page.spacecraft.map((sc) => {
    const heard = push.heard[sc.id];
    const inContact = contact.has(sc.id) ? contact.get(sc.id) : sc.in_contact;
    return heard === undefined && inContact === sc.in_contact
      ? sc
      : { ...sc, last_received_at: heard ?? sc.last_received_at, in_contact: inContact ?? null };
  });
  return {
    ...page,
    observed_at: push.observed_at,
    stale_after_s: push.stale_after_s,
    last_received_at: push.last_received_at,
    counts: push.counts,
    commands: push.commands,
    limits: push.limits,
    planes: push.planes,
    ...(push.telemetry === undefined ? {} : { telemetry: push.telemetry }),
    // No receipt or contact flag moved: the rows are the ones held, and so is their array.
    spacecraft: rows.every((row, at) => row === page.spacecraft[at]) ? page.spacecraft : rows,
  };
}
