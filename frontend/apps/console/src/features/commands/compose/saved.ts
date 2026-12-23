import type { MissionId } from "@/api/index.ts";
import { PRIORITY_NORMAL } from "../priority.ts";
import { MAX_TARGETS } from "../groups/bounds.ts";
import { DecodeError, decoders as d, decode, type Decoded } from "@/api/index.ts";
import { fleetStates, type FleetState } from "@/features/fleet/index.ts";
import { catalogRevisionWords, fetchCommand } from "../api.ts";
import { newItem, type StackItem } from "./stack.ts";
import { type StoredDraft, type ComposeFields, savedReader } from "../api.ts";
export type DraftSaved = Decoded<typeof savedReader>;

/**
 * 409 command_draft_changed: the revision another tab or device saved. Null when the draft is gone
 * (details `{revision: null, saved_at: null}`: submitted or discarded elsewhere, api).
 */
export function changedBy(details: unknown): DraftSaved | null {
  const r = decode(savedReader, details);
  return r.ok ? r.value : null;
}

const text = (v: unknown, path = ""): Readonly<Record<string, string>> => {
  if (typeof v !== "object" || v === null || Array.isArray(v))
    throw new DecodeError(path, "object");
  const out: Record<string, string> = {};
  for (const [k, value] of Object.entries(v)) out[k] = d.string(value, `${path}.${k}`);
  return out;
};
/** argument id → spacecraft id → raw text (B2); older documents have `{}` or nothing. */
const perTargetText = (
  v: unknown,
  path = "",
): Readonly<Record<string, Readonly<Record<string, string>>>> => {
  if (typeof v !== "object" || v === null || Array.isArray(v))
    throw new DecodeError(path, "object");
  const out: Record<string, Readonly<Record<string, string>>> = {};
  for (const [k, value] of Object.entries(v)) out[k] = text(value, `${path}.${k}`);
  return out;
};
const isFleetState = (s: string): s is FleetState => (fleetStates as readonly string[]).includes(s);

export const targetQueryReader = d.object({
  plane: d.nullable(d.integer),
  profile: d.nullable(d.token),
  states: d.array(d.token, 10),
  // bound: a request names at most max_targets, 5000 (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  explicit: d.array(d.token, MAX_TARGETS),
});

const documentReader = d.object({
  schema_version: d.literal(1),
  title: d.string,
  log_entry: d.string,
  target_query: targetQueryReader,
  endpoints: text,
  // bound: the operator's own saved draft, no server cap on its body; a request admits 16 commands (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
  stack: d.array(
    d.object({
      command_id: d.token,
      values: text,
      per_target: d.optional((v, path = "") => perTargetText(v, path)),
    }),
    500,
  ),
  release: d.object({
    mode: d.oneOf(["next_contact", "not_before"] as const),
    not_before: d.nullable(d.timestamp),
    /** U68: absent on drafts saved before expiry and priority existed. */
    expires_at: d.optional(d.nullable(d.timestamp)),
    priority: d.optional(d.integer),
  }),
  requested_approver_user_id: d.nullable(d.token),
  sent_back_from: d.nullable(d.token),
});

/** Nothing worth keeping: no targets, commands, title or log. */
export const isBlank = (f: ComposeFields) =>
  f.stack.length === 0 &&
  f.query.explicit.length === 0 &&
  f.query.plane === null &&
  f.query.profile === null &&
  f.query.states.length === 0 &&
  !f.title.trim() &&
  !f.log.trim();

export type Restored = Readonly<{
  fields: ComposeFields;
  /** The catalog revision the stack was read from, for C2's line. */
  revisionId: string | null;
  catalogRev: string | null;
  /** Stacked commands the active catalog no longer has (left out). */
  gone: number;
}>;

/**
 * A saved document back into Compose's state. Commands are re-read from the active catalog;
 * saved text is kept per argument that still exists, even when invalid (C2 flags it).
 */
export async function restoreDraft(
  missionId: MissionId,
  stored: StoredDraft,
): Promise<{ ok: true; value: Restored } | { ok: false; message: string }> {
  const doc = decode(documentReader, stored.document);
  if (!doc.ok) return { ok: false, message: "This draft was saved in a form Compose can't read." };
  const v = doc.value;
  const missing = new Set(stored.catalog.missing_command_ids);
  const stack: StackItem[] = [];
  let gone = 0;
  let revisionId: string | null = null;
  let catalogRev: string | null = null;
  for (const s of v.stack) {
    const r = missing.has(s.command_id) ? null : await fetchCommand(missionId, s.command_id);
    if (r && !r.ok) return { ok: false, message: "Couldn't read the draft's commands." };
    const detail = r?.value.command;
    if (!r || !detail) {
      gone += 1;
      continue;
    }
    revisionId = r.value.revision_id;
    catalogRev = catalogRevisionWords(r.value.catalog_revision);
    const item = newItem(detail);
    const values = { ...item.values };
    for (const arg of detail.arguments) {
      const saved = s.values[arg.id];
      if (saved !== undefined) values[arg.id] = saved;
    }
    // Per target only for arguments the command still has.
    const known = new Set(detail.arguments.map((a) => a.id));
    const perTarget = Object.fromEntries(
      Object.entries(s.per_target ?? {}).filter(([arg]) => known.has(arg)),
    );
    stack.push({ ...item, values, perTarget });
  }
  const nb = v.release.not_before;
  return {
    ok: true,
    value: {
      fields: {
        title: v.title,
        log: v.log_entry,
        query: { ...v.target_query, states: v.target_query.states.filter(isFleetState) },
        endpoints: v.endpoints,
        stack,
        release: {
          ...(v.release.mode === "not_before"
            ? { mode: "not_before" as const, notBefore: nb ? Date.parse(nb) : null }
            : { mode: "next_contact" as const, notBefore: null }),
          expiresAt: v.release.expires_at ? Date.parse(v.release.expires_at) : null,
          priority: v.release.priority ?? PRIORITY_NORMAL,
        },
        approver: v.requested_approver_user_id ?? "",
        sentBackFrom: v.sent_back_from,
      },
      revisionId,
      catalogRev,
      gone,
    },
  };
}
