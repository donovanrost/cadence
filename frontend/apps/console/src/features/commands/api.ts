import type { MissionId, Reader } from "@/api/index.ts";
import { decoders as d, request, type ApiResult, type Decoded } from "@/api/index.ts";
import type { TargetQuery } from "./compose/targets.ts";
import type { StackItem } from "./compose/stack.ts";
import type { Release } from "./compose/draft.ts";

/** Contract: docs/apogee/api/commanding.md (M17, the active command catalog). */

/** The human catalog revision ("CATALOG rev 14"); null when none records the model (commanding.md). */
export const catalogRevisionReader = d.optional(
  d.nullable(d.object({ id: d.token, number: d.nullable(d.integer), label: d.nullable(d.string) })),
);
export const catalogRevisionWords = (
  r: Readonly<{ number: number | null; label: string | null }> | null | undefined,
) => (r ? (r.number !== null ? `Catalog rev ${r.number}` : r.label) : null);

const basis = {
  state: d.oneOf(["active", "not_active"] as const),
  revision_id: d.nullable(d.token),
  catalog_revision: catalogRevisionReader,
  plan_id: d.nullable(d.token),
  activation_id: d.nullable(d.token),
};

/** commanding.md: a command's significance (null when the catalog gives none). */
export const significance = d.nullable(
  d.oneOf(["routine", "warning", "critical", "hazardous"] as const),
);

const listFields = {
  id: d.token,
  name: d.string,
  display_name: d.nullable(d.string),
  description: d.nullable(d.string),
  subsystem: d.nullable(d.string),
  group: d.nullable(d.string),
  significance,
  critical: d.boolean,
  hazardous: d.boolean,
  second_go_required: d.boolean,
  argument_count: d.integer,
};
const commandSummary = d.object(listFields);
export type CommandSummary = Decoded<typeof commandSummary>;

/** Argument values are JSON text (uint64-safe); kept as text and parsed per type in args.ts. */
const argument = d.object({
  id: d.token,
  name: d.string,
  description: d.nullable(d.string),
  // Typing rule (1), lead: a new argument type mustn't fail the whole catalog read; it reads
  // "unrecognized" and that argument renders read-only (args.ts).
  type: d.known(["integer", "float", "string", "binary", "boolean", "enumerated"] as const),
  required: d.boolean,
  default_value_json: d.nullable(d.string),
  fixed_value_json: d.nullable(d.string),
  // bound: a command value list holds at most 4096 entries (packages/cadence_catalog/lib/cadence/catalog/command/wire_encoding.ex:13,153)
  hazardous_values_json: d.array(d.string, 4_096),
  // bound: a command value list holds at most 4096 entries (packages/cadence_catalog/lib/cadence/catalog/command/wire_encoding.ex:13,153)
  choices: d.array(d.object({ label: d.string, value_json: d.string }), 4_096),
  valid_range: d.nullable(
    d.object({ minimum_json: d.nullable(d.string), maximum_json: d.nullable(d.string) }),
  ),
  unit: d.nullable(d.string),
  /**
   * B2's Now column (api, per-target values): the point whose value is this argument's current
   * setting, from the verifier that compares a point with this argument; null when none.
   */
  current_point: d.optional(
    d.nullable(d.object({ id: d.token, name: d.string, unit: d.nullable(d.string) })),
  ),
});
export type CommandArgument = Decoded<typeof argument>;
export const commandArgumentReader = argument;

export const commandDetail = d.object({
  ...listFields,
  opcode_json: d.nullable(d.string),
  apid: d.nullable(d.integer),
  release_policy_hint: d.nullable(d.string),
  // bound: encoded argument values are at most 4096 entries (packages/cadence_catalog/lib/cadence/catalog/command/wire_encoding.ex:52); a request carries at most 64 (apps/cadence_commanding/lib/cadence/commanding/requests/contracts/argument_document.ex:4)
  arguments: d.array(argument, 4_096),
  // bound: at most 64 verifiers per command, refused at import (packages/cadence_catalog/lib/cadence/catalog/mission_model/validator.ex: @max_command_verifiers)
  verifiers: d.array(
    d.object({
      id: d.token,
      name: d.string,
      // commanding.md: acceptance | start | completion | custom
      phase: d.knownText(["acceptance", "start", "completion", "custom"] as const),
      timeout_ms: d.nullable(d.integer),
    }),
    64,
  ),
});
export type CommandDetail = Decoded<typeof commandDetail>;

// bound: the catalog page limit, at most 500 (apps/cadence_web/lib/cadence_web/console/commanding/command_catalog_controller.ex:14)
export const catalogReader = d.object({ ...basis, commands: d.array(commandSummary, 500) });
export type Catalog = Decoded<typeof catalogReader>;
export const commandReader = d.object({ ...basis, command: d.nullable(commandDetail) });

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/commands`;

export function fetchCatalog(
  missionId: MissionId,
  q: string,
  signal?: AbortSignal,
): Promise<ApiResult<Catalog>> {
  const params = new URLSearchParams({ limit: "200", ...(q ? { q } : {}) });
  return request(
    `${base(missionId)}?${params.toString()}`,
    catalogReader,
    signal ? { signal } : {},
  );
}

export function fetchCommand(missionId: MissionId, commandId: string, signal?: AbortSignal) {
  return request(
    `${base(missionId)}/${encodeURIComponent(commandId)}`,
    commandReader,
    signal ? { signal } : {},
  );
}

/**
 * The operator's saved Compose draft (commanding.md §Compose draft): one per user per mission,
 * inert, autosaved. The document is Compose's editor state, opaque to the server; values stay
 * raw text so invalid input survives a reload (only preflight validates).
 */
const draftPath = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/command-draft`;

export const savedReader = d.object({ revision: d.integer, saved_at: d.timestamp });

const opaque: Reader<unknown> = (value) => value;

const storedReader = d.object({
  revision: d.integer,
  saved_at: d.timestamp,
  document: opaque,
  catalog: d.object({
    revision_saved: d.nullable(d.string),
    revision_now: d.nullable(d.string),
    // bound: the saved draft's own stack, capped at 500 in compose/saved.ts; a request admits 16 commands (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32)
    missing_command_ids: d.array(d.token, 500),
  }),
});

export type StoredDraft = Decoded<typeof storedReader>;

/** GET's body: `{draft: <draft> | null}`, with no 404 for "no draft" (qa a11y #6, api 444a187fc). */
export const draftReplyReader = d.object({ draft: d.nullable(storedReader) });

/** The caller's draft, or null when there is none. */
export async function fetchComposeDraft(
  missionId: MissionId,
  signal?: AbortSignal,
): Promise<ApiResult<StoredDraft | null>> {
  const r = await request(draftPath(missionId), draftReplyReader, signal ? { signal } : {});
  return r.ok ? { ok: true, value: r.value.draft } : r;
}

export function saveComposeDraft(
  missionId: MissionId,
  document: ComposeDocument,
  expectedRevision: number | null,
) {
  return request(draftPath(missionId), savedReader, {
    method: "PUT",
    body: { document, expected_revision: expectedRevision },
  });
}

export function discardComposeDraft(missionId: MissionId) {
  return request(draftPath(missionId), () => null, { method: "DELETE" });
}

export type ComposeFields = Readonly<{
  title: string;
  log: string;
  query: TargetQuery;
  endpoints: Readonly<Record<string, string>>;
  stack: readonly StackItem[];
  release: Release;
  approver: string;
  sentBackFrom: string | null;
}>;

export type ComposeDocument = ReturnType<typeof toDocument>;

/** Compose's state as the server stores it (schema_version 1). */
export function toDocument(f: ComposeFields) {
  return {
    schema_version: 1 as const,
    title: f.title,
    log_entry: f.log,
    origin: f.sentBackFrom === null ? null : { kind: "sent_back" as const, id: f.sentBackFrom },
    target_query: {
      plane: f.query.plane,
      profile: f.query.profile,
      states: [...f.query.states],
      explicit: [...f.query.explicit],
    },
    endpoints: { ...f.endpoints },
    stack: f.stack.map((i) => ({
      key: i.key,
      command_id: i.command.id,
      values: { ...i.values },
      per_target: Object.fromEntries(
        Object.entries(i.perTarget).map(([arg, byTarget]) => [arg, { ...byTarget }]),
      ),
    })),
    release: {
      mode: f.release.mode,
      not_before:
        f.release.mode === "not_before" && f.release.notBefore !== null
          ? new Date(f.release.notBefore).toISOString()
          : null,
      expires_at: f.release.expiresAt === null ? null : new Date(f.release.expiresAt).toISOString(),
      priority: f.release.priority,
    },
    requested_approver_user_id: f.approver || null,
    sent_back_from: f.sentBackFrom,
  };
}
