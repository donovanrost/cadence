import { decode, decoders as d, isKnown, type Decoded } from "@/api/index.ts";
import { plural, formatWhen } from "@/ui";
import {
  type WindowContext,
  resultReader,
  releaseCode,
  groupRefusalCodes,
  stopCodes,
  raw,
  windowClosedClause,
} from "./api/release.ts";
export type ReleaseCode = Decoded<typeof releaseCode>;
// free-text: the server's fallback sentence for a code the console doesn't word
const messageDetails = d.object({ message: d.optional(d.nullable(d.string)) });
export type ReleaseResult = Decoded<typeof resultReader>;

/** A member's latest named-release stop (null once a later release clears it). */
export const releaseRefusalReader = d.object({
  code: releaseCode,
  details: d.optional(d.nullable(raw)),
  at: d.timestamp,
  realized_contact_id: d.nullable(d.token),
  booked: d.nullable(d.boolean),
});
export type ReleaseRefusal = Decoded<typeof releaseRefusalReader>;

/** ux's ruled clauses (e8d04f6b2); `sc` is the spacecraft's name, or "the contact's spacecraft". */
const CLAUSES: Readonly<
  Record<
    Exclude<(typeof groupRefusalCodes | typeof stopCodes)[number], "command_window_closed">,
    (sc: string) => string
  >
> = {
  command_group_not_found: () => "the request wasn't found",
  command_group_not_armed: () => "the request isn't queued for a contact",
  release_contact_not_target_spacecraft: (sc) => `it has no uplinks for ${sc}`,
  command_group_nothing_to_release: (sc) => `its uplinks to ${sc} have already gone or ended`,
  command_queue_entry_not_next_for_release: (sc) =>
    `an earlier queued uplink to ${sc} has to go first`,
  earlier_command_failed: () => "an earlier uplink in it failed",
  command_release_refused: () => "the uplink transport refused it",
  release_basis_changed: () => "the configuration it was approved against has changed",
};

/** One code's clause, lower-case and without a final stop; unknown codes use the server's message. */
export function releaseClause(code: ReleaseCode, details: unknown, c: WindowContext): string {
  if (code === "command_window_closed") return windowClosedClause(details, c);
  if (isKnown(code)) return CLAUSES[code](c.spacecraft ?? "the contact's spacecraft");
  const message = decode(messageDetails, details);
  const text = message.ok ? message.value.message : null;
  return text ? text.replace(/[.!?]+$/, "") : code.unrecognized.replaceAll("_", " ");
}

/** A member's line from its latest stop: "Not released: the pass has ended (LOS 03:19Z)." */
export function refusalLine(
  r: ReleaseRefusal,
  c: Omit<WindowContext, "at" | "booked"> = {},
): string {
  return `Not released: ${releaseClause(r.code, r.details, { ...c, at: new Date(r.at), booked: r.booked })}.`;
}

/** One group's outcome after a named release. */
export function resultLine(r: ReleaseResult, c: WindowContext): string {
  const sent = r.released_entry_ids.length;
  const left = r.not_attempted_entry_ids.length;
  if (r.outcome === "released") return `Released ${plural(sent, "uplink")}.`;
  const why = r.stopped ?? r.refused;
  const clause = why ? releaseClause(why.code, why.details, c) : "the server didn't say why";
  if (r.outcome === "stopped" && sent > 0)
    return `Released ${plural(sent, "uplink")}, then stopped: ${clause}.${left ? ` ${plural(left, "uplink")} still queued.` : ""}`;
  return `Not released: ${clause}.`;
}

/** ux U46 (a): the command-window line from the pass times, not the snapshot. */
export function windowLine(startsAt: string, endsAt: string | null | undefined, now: Date) {
  if (now.getTime() < Date.parse(startsAt))
    return `Command window opens at AOS ${formatWhen(startsAt, now)}.`;
  if (!endsAt) return null;
  return now.getTime() >= Date.parse(endsAt)
    ? `Command window closed at LOS ${formatWhen(endsAt, now)}.`
    : `Command window open until LOS ${formatWhen(endsAt, now)}.`;
}

/** ux U46 sheet body: "EARENDIL-001's contact at SVA, started by Mira K. at 00:12Z, wasn't …". */
export function unbookedSheetBody(
  spacecraft: string | null,
  station: string | null,
  startedBy: string | null,
  startedAt: string | null,
  groups: number,
  now: Date,
  armed = groups,
): string {
  const whose = spacecraft ? `${spacecraft}'s contact` : "This contact";
  const where = station ? ` at ${station}` : "";
  const by = startedBy
    ? `, started by ${startedBy}${startedAt ? ` at ${formatWhen(startedAt, now)}` : ""},`
    : startedAt
      ? `, started at ${formatWhen(startedAt, now)},`
      : "";
  const rest =
    armed > groups
      ? ` ${armed} are armed and one release takes the first ${groups}, oldest first; the other ${armed - groups} stay armed.`
      : "";
  return `${whose}${where}${by} wasn't booked as a pass. Release ${plural(groups, "request")} to it anyway?${rest}`;
}

/** What the request log needs to word a named release beyond the event (ux U46). */
export type ReleaseLogContext = Readonly<{
  /** "SVA 03:10Z" ("SVA 11-12 03:10Z" on another day, §4) for the booked pass with this id. */
  passLabel?: ((realizedContactId: string, at: Date) => string | null) | undefined;
  /** The contact's spacecraft, only when it's known to be that one (U25). */
  spacecraftOf?: ((realizedContactId: string | null) => string | null) | undefined;
}>;

type ContactRef = Readonly<{ realized_contact_id?: string | null | undefined }>;
type LabelSource = Readonly<{
  spacecraft?: Readonly<{ name: string | null }> | undefined;
  pass:
    | (ContactRef &
        Readonly<{
          station: Readonly<{ code: string | null; name: string | null }>;
          starts_at: string;
        }>)
    | null;
  contact?: ContactRef | null | undefined;
}>;

/**
 * The group's uplink block as log context. ux (U25): the spacecraft is named only when it's known
 * to be the contact's: the group's only target, or the block's own pass or contact (whose
 * spacecraft api names). Otherwise the clause says "the contact's spacecraft".
 */
export function releaseLogContext(
  uplink: LabelSource | null | undefined,
  onlyTarget: string | null,
): ReleaseLogContext {
  const pass = uplink?.pass ?? null;
  const ours = (id: string | null) =>
    id !== null &&
    (pass?.realized_contact_id === id || uplink?.contact?.realized_contact_id === id);
  return {
    spacecraftOf: (id) => onlyTarget ?? (ours(id) ? (uplink?.spacecraft?.name ?? null) : null),
    passLabel: (id, at) => {
      if (!pass || pass.realized_contact_id !== id) return null;
      const code = pass.station.code ?? pass.station.name;
      const when = formatWhen(pass.starts_at, at);
      return code ? `${code} ${when}` : when;
    },
  };
}
