import { isKnown } from "@/api";
import {
  who,
  type ChangeSet,
  type FieldErrorCode,
  type Preview,
  type StageOp,
} from "@/features/changes/index.ts";
import { formatShort } from "@/ui";

/**
 * #1201: the provider's name for a spacecraft (its provider spacecraft reference, `source_ref`),
 * set on Setup › Spacecraft › one › Routing. It lives on the managed source endpoint and is staged
 * through the reviewed `source_endpoint` kind. Without it bookings are refused with
 * `missing_provider_spacecraft_reference` (#1196).
 */

/** The anchor the booking refusal links to (scheduling's "Set provider name"). */
export const PROVIDER_NAME_ANCHOR = "provider-name";

/** api setup.md: the server keeps 1–200 characters, trimmed. */
const MAX_LENGTH = 200;

/** The staged change: the one op the server's contract names (ground #1204). */
export const providerNameOp = (endpointId: string, value: string): StageOp => ({
  kind: "source_endpoint",
  action: "update",
  entity_id: endpointId,
  changes: [{ path: "source_ref", value }],
});

/** Changes line: "EARENDIL-312 · set provider name to “E312”". */
export const providerNameSummary = (spacecraft: string, value: string): string =>
  `${spacecraft} · set provider name to “${value}”`;

/** The typed name, trimmed as the server keeps it, or why it can't be staged. */
export function readProviderName(
  text: string,
): Readonly<{ ok: true; value: string }> | Readonly<{ ok: false; error: string }> {
  const value = text.trim();
  if (value === "") return { ok: false, error: "Enter the provider's name for this spacecraft." };
  if (value.length > MAX_LENGTH)
    return { ok: false, error: `Use ${MAX_LENGTH} characters or fewer.` };
  return { ok: true, value };
}

/** A provider name another change in the open set stages for this endpoint. */
export type StagedProviderName = Readonly<{
  /** null: the staged change clears it. */
  value: string | null;
  /** "Staged by Mira K. at 11-16 21:00Z" (U25: a nameless author drops from the line). */
  line: string;
}>;

/**
 * The open set's provider name for this endpoint, read from its ops' `payload.changes` (the
 * server's staged value), never inferred. The last one wins, as in the Operation panel's switches.
 */
export function stagedProviderName(
  set: Pick<ChangeSet, "changes"> | null | undefined,
  endpointId: string,
): StagedProviderName | null {
  let staged: StagedProviderName | null = null;
  for (const change of set?.changes ?? [])
    for (const op of change.ops) {
      if (op.kind !== "source_endpoint" || op.entity_id !== endpointId) continue;
      if (!op.paths.includes("source_ref")) continue;
      const value = sourceRefOf(op.payload);
      if (value === undefined) continue;
      const by = who(change.author);
      const at = formatShort(new Date(change.staged_at));
      staged = { value, line: by ? `Staged by ${by} at ${at}` : `Staged at ${at}` };
    }
  return staged;
}

function sourceRefOf(payload: unknown): string | null | undefined {
  if (typeof payload !== "object" || payload === null || !("changes" in payload)) return undefined;
  const changes = payload.changes;
  if (!Array.isArray(changes)) return undefined;
  for (const c of changes as unknown[])
    if (
      typeof c === "object" &&
      c !== null &&
      "path" in c &&
      c.path === "source_ref" &&
      "value" in c
    )
      return typeof c.value === "string" || c.value === null ? c.value : undefined;
  return undefined;
}

/**
 * The dry run's refusal on the name field: a taken name in the console's words (#1196: the name is
 * unique among the spacecraft's source endpoints), any other `source_ref` error as the server's.
 * Null when the dry run has nothing to say about the field.
 */
export function providerNameError(preview: Preview, spacecraft: string): string | null {
  for (const check of preview.checks)
    for (const item of check.items)
      for (const problem of item.errors ?? []) {
        // compared-as-text: error paths are the kind schema's field paths, an open set (fe-setup).
        if (problem.path !== "source_ref") continue;
        const code = problem.code;
        return code && isKnown(code)
          ? FIELD_WORDS[code](spacecraft, problem.details?.spacecraft_name ?? null)
          : problem.message;
      }
  return null;
}

/** The dry run's other validation errors (not on the name), as lines for the callout. */
export function otherProblems(preview: Preview): readonly string[] {
  return preview.checks.flatMap((check) =>
    check.verdict === "no_go"
      ? check.items.flatMap((item) =>
          (item.errors ?? [])
            // compared-as-text: error paths are the kind schema's field paths, an open set.
            .filter((e) => e.path !== "source_ref")
            .map((e) => e.message),
        )
      : [],
  );
}

/** source_ref_taken on its field. */
export const takenLine = (spacecraft: string): string =>
  `Another source endpoint of ${spacecraft} already uses this provider name. Use another name.`;
/** source_ref_used_by_spacecraft (#1214): another craft of the mission already has that name. */
export const usedByLine = (other: string | null): string =>
  `${other ?? "Another spacecraft"} already uses this provider name. Use another name.`;
const FIELD_WORDS: Readonly<
  Record<FieldErrorCode, (spacecraft: string, other: string | null) => string>
> = {
  source_ref_taken: (spacecraft) => takenLine(spacecraft),
  source_ref_used_by_spacecraft: (_spacecraft, other) => usedByLine(other),
};

/** 409 path_already_staged: someone else's open change already sets it; the way back is that change. */
export const providerNameAlreadyStaged = (spacecraft: string): string =>
  `Not staged: a provider name for ${spacecraft} is already staged by someone else in the open change set. Discard that change in Setup › Changes to change it.`;

/** What the live value means, said with it. */
export const liveSentence = (spacecraft: string, live: string | null): string =>
  live === null
    ? `Not set. Bookings for ${spacecraft} are refused until it is.`
    : `Scheduling sends this name to search and book passes for ${spacecraft}.`;

/** Why there's nothing to set yet (`exists: false`), and the honest next step when there is one. */
export const noEndpointSentence = (spacecraft: string, canStage: boolean): string =>
  `Can't be set yet: no route or telemetry app has created ${spacecraft}'s source endpoint.${
    canStage ? " Add a route above, then set the provider name here." : ""
  }`;
