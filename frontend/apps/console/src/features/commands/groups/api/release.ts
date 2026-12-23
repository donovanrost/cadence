import { MAX_MEMBERS } from "../bounds.ts";
import {
  type Reader,
  decoders as d,
  type Decoded,
  decode,
  type ApiError,
  isError,
  detailsOf,
  type MissionId,
  type ApiResult,
  request,
} from "@/api/index.ts";
import { formatWhen } from "@/ui";

/**
 * U46 named release (DECISIONS #84; api's shape 11-14): an operator sends the armed groups into one
 * live contact by naming it. Only hand-started contacts offer it (lead), and they confirm first
 * (ux's danger sheet). Codes are known-text: domain adds them, and an unknown one reads as words.
 */

/** A refusal's details as sent; each code's shape is read where it's worded. */
export const raw: Reader<unknown> = (value) => value;

export const groupRefusalCodes = [
  "command_group_not_found",
  "command_group_not_armed",
  "release_contact_not_target_spacecraft",
  "command_group_nothing_to_release",
] as const;

export const stopCodes = [
  "command_window_closed",
  "command_queue_entry_not_next_for_release",
  "earlier_command_failed",
  "command_release_refused",
  "release_basis_changed",
] as const;

export const releaseCode = d.knownText([...groupRefusalCodes, ...stopCodes]);

export const windowWhys = ["outside_pass", "uplink_leg_dropped"] as const;

/** command_window_closed's details: the contact's own times, so a gone contact still reads. */
const windowClosed = d.object({
  why: d.known(windowWhys),
  starts_at: d.optional(d.nullable(d.timestamp)),
  ends_at: d.optional(d.nullable(d.timestamp)),
});

const outcomes = ["released", "stopped", "refused"] as const;

export const resultReader = d.object({
  command_group_id: d.token,
  outcome: d.known(outcomes),
  // bound: a release names at most max_members entries, 20000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  released_entry_ids: d.array(d.token, MAX_MEMBERS),
  // bound: a release names at most max_members entries, 20000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  not_attempted_entry_ids: d.array(d.token, MAX_MEMBERS),
  stopped: d.nullable(
    d.object({
      command_queue_entry_id: d.token,
      command_request_id: d.token,
      code: releaseCode,
      details: d.optional(d.nullable(raw)),
    }),
  ),
  refused: d.nullable(d.object({ code: releaseCode, details: d.optional(d.nullable(raw)) })),
});

const releaseReader = d.object({
  realized_contact_id: d.token,
  booked: d.boolean,
  // bound: one result per command group, at most 50 (apps/cadence_web/lib/cadence_web/console/contacts/contact_release_controller.ex:21)
  results: d.array(resultReader, 50),
});

export type Release = Decoded<typeof releaseReader>;

export type WindowContext = Readonly<{
  /** The moment the window was judged: the refusal's `at`, or now for a whole-request 409. */
  at: Date;
  /** false for a hand-started contact: it reads "contact", not "pass". */
  booked?: boolean | null | undefined;
  provider?: string | null | undefined;
  /** The spacecraft the screen names (U25), for the per-spacecraft clauses. */
  spacecraft?: string | null | undefined;
}>;

/** ux U46 (b): why the command window was closed, as a clause after "Not released: ". */
export function windowClosedClause(details: unknown, c: WindowContext): string {
  const w = decode(windowClosed, details);
  if (!w.ok || w.value.why === "unrecognized") return "the command window is closed";
  const contact = c.booked === false;
  if (w.value.why === "uplink_leg_dropped")
    return `${c.provider ?? "the provider"} dropped the uplink from this ${contact ? "contact" : "pass"}`;
  const { starts_at: aos, ends_at: los } = w.value;
  const t = c.at.getTime();
  // ux: a hand-started contact has no AOS or LOS; a booked pass keeps them.
  if (aos && t < Date.parse(aos))
    return contact
      ? "the contact hasn't started"
      : `the pass hasn't started (AOS ${formatWhen(aos, c.at)})`;
  if (los && t >= Date.parse(los))
    return contact
      ? `the contact ended at ${formatWhen(los, c.at)}`
      : `the pass has ended (LOS ${formatWhen(los, c.at)})`;
  if (contact && !los && w.value.why === "outside_pass") return "the contact has ended";
  return "the command window is closed";
}

export type ReleaseOutcome =
  | Readonly<{ kind: "done"; release: Release }>
  | Readonly<{ kind: "confirm" }>
  | Readonly<{ kind: "refused"; text: string }>;

/** Who may release (operate_mission, fresh human): the no-access line. */
export const NO_ACCESS_RELEASE = "Operators with mission access can release commands.";

const notReleasable = d.object({ state: d.knownText(["stopped", "completed"] as const) });

/** Whole-request refusals (nothing went out). `confirm` asks for ux's danger sheet. */
export function releaseErrorWords(e: ApiError, c: WindowContext): ReleaseOutcome {
  const no = (text: string): ReleaseOutcome => ({ kind: "refused", text });
  if (isError(e, "command_window_closed"))
    return no(`Not released: ${windowClosedClause("details" in e ? e.details : null, c)}.`);
  if (isError(e, "unbooked_contact_unconfirmed")) return { kind: "confirm" };
  if (isError(e, "realized_contact_not_found"))
    return no("Not released: the contact wasn't found.");
  if (isError(e, "realized_contact_not_releasable"))
    return no(
      detailsOf(e, notReleasable)
        ? "Not released: the contact has ended."
        : "Not released: the contact can't take releases now.",
    );
  if (e.kind === "forbidden") return no(NO_ACCESS_RELEASE);
  if (isError(e, "invalid_params"))
    return no("Not released: the server didn't accept the list of requests. Reload and try again.");
  if (e.kind === "unavailable" || e.kind === "malformed")
    return no("No answer from the server, so some uplinks may have gone. Reload to check.");
  const message = "message" in e ? e.message : "the server didn't say why";
  return no(`Not released: ${message.replace(/[.!?]+$/, "")}.`);
}

/** POST …/contacts/:realized_contact_id/release, groups in the order given (queue order). */
export async function releaseOnContact(
  missionId: MissionId,
  realizedContactId: string,
  groupIds: readonly string[],
  confirmUnbooked: boolean,
  c: WindowContext,
): Promise<ReleaseOutcome> {
  const r: ApiResult<Release> = await request(
    `/missions/${encodeURIComponent(missionId)}/contacts/${encodeURIComponent(realizedContactId)}/release`,
    releaseReader,
    {
      method: "POST",
      body: { command_group_ids: groupIds, confirm_unbooked: confirmUnbooked },
    },
  );
  return r.ok ? { kind: "done", release: r.value } : releaseErrorWords(r.error, c);
}
