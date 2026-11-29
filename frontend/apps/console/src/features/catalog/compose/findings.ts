import { decode, decoders as d, type Decoded, type Reader } from "@/api/index.ts";
import { catalogRevision, identity } from "./api.ts";

/**
 * D4 (#545, setup.md › Mission compositions): what a preview and an applied answer say about a
 * composition. The shared preview reader keeps only the detail keys it words, so these read the
 * raw answer beside it.
 */

// ---- What the preview says about a composition --------------------------------------------

const against = d.variant("kind", {
  layer: d.object({
    kind: d.literal("layer"),
    layer_id: d.token,
    mount: d.string,
    catalog_revision: d.nullable(catalogRevision),
  }),
  primary_name: d.object({
    kind: d.literal("primary_name"),
    // free-text: the top catalog's colliding top-level name
    name: d.string,
    layer_id: d.token,
    catalog_revision: d.nullable(catalogRevision),
  }),
});
const collision = d.object({ layer: d.token, mount: d.string, against });
const rekey = d.object({
  layer: d.token,
  from: d.string,
  to: d.string,
  compositions_count: d.integer,
  identities_count: d.integer,
  identities: d.array(identity, 10),
});
const compileNoGo = d.object({
  // free-text: the blocking compiler diagnostic's code (an open set), shown in Technical details
  code: d.token,
  layer: d.nullable(d.token),
});

export type CompositionCheck =
  | Readonly<{ reason: "mm_mount_collision"; details: Decoded<typeof collision> }>
  | Readonly<{ reason: "mm_rekey"; details: Decoded<typeof rekey> }>
  | Readonly<{ reason: "mm_compile_no_go"; details: Decoded<typeof compileNoGo> }>
  /** One of the three whose details this console can't read: said generically, never dropped. */
  | Readonly<{ reason: "unreadable"; sentence: string | null }>;

/** A composition finding read by its reason: undefined for another reason, null when unreadable. */
function readCheck(reason: string | null, details: unknown): CompositionCheck | null | undefined {
  switch (reason) {
    case "mm_mount_collision": {
      const r = decode(collision, details);
      return r.ok ? { reason, details: r.value } : null;
    }
    case "mm_rekey": {
      const r = decode(rekey, details);
      return r.ok ? { reason, details: r.value } : null;
    }
    case "mm_compile_no_go": {
      const r = decode(compileNoGo, details);
      return r.ok ? { reason, details: r.value } : null;
    }
    case null:
    default:
      return undefined;
  }
}

/** The field error codes the server gives for a composition document (setup.md). */
export const compositionFieldCodes = [
  "composition_too_many_catalogs",
  "composition_empty",
  "mount_invalid",
  "mount_too_deep",
  "primary_mount_taken",
  "composition_layer_unknown",
  "composition_layer_repeated",
  "composition_exists",
] as const;
export type CompositionFieldCode = (typeof compositionFieldCodes)[number];
const fieldDetails = d.object({
  index: d.optional(d.integer),
  max: d.optional(d.integer),
  composition_id: d.optional(d.token),
  number: d.optional(d.integer),
});
export type CompositionFieldError = Readonly<{
  code: CompositionFieldCode | null;
  // free-text: the server's sentence, shown for a code this console doesn't word
  message: string;
  details: Decoded<typeof fieldDetails>;
}>;

const rawError = d.object({
  message: d.string,
  code: d.optional(d.nullable(d.string)),
  details: d.optional((v: unknown) => v),
});
const NO_DETAILS: Decoded<typeof fieldDetails> = {
  index: undefined,
  max: undefined,
  composition_id: undefined,
  number: undefined,
};
const readFieldError = (e: Decoded<typeof rawError>): CompositionFieldError => {
  const details = decode(fieldDetails, e.details ?? {});
  const code = compositionFieldCodes.find((c) => c === e.code) ?? null;
  return { code, message: e.message, details: details.ok ? details.value : NO_DETAILS };
};

/**
 * The preview's composition findings, read from the raw answer beside the shared preview reader
 * (which keeps only the detail keys it words). Items are diagnostics: an item whose details don't
 * read becomes `unreadable` with the server's sentence, never a failed preview.
 */
export const compositionFindings: Reader<{
  checks: readonly CompositionCheck[];
  fieldErrors: readonly CompositionFieldError[];
}> = (value, path = "") => {
  const shape = d.object({
    checks: d.array(
      d.object({
        items: d.array(
          d.object({
            reason: d.optional(d.nullable(d.string)),
            sentence: d.optional(d.nullable(d.string)),
            details: d.optional((v: unknown) => v),
            errors: d.optional(d.array(rawError, 200)),
          }),
          500,
        ),
      }),
      20,
    ),
  })(value, path);
  const items = shape.checks.flatMap((c) => c.items);
  const checks = items.flatMap((item): CompositionCheck[] => {
    const read = readCheck(item.reason ?? null, item.details);
    if (read === undefined) return [];
    return [read ?? { reason: "unreadable", sentence: item.sentence ?? null }];
  });
  const fieldErrors = items.flatMap((i) => (i.errors ?? []).map(readFieldError));
  return { checks, fieldErrors };
};

/** A refused stage's field errors (`invalid_op` details), read with their codes. */
export const invalidOpFieldErrors: Reader<readonly CompositionFieldError[]> = (value, path = "") =>
  d
    .object({ errors: d.array(rawError, 200) })(value, path)
    .errors.map(readFieldError);

/** An applied submit or review answer's compositions (setup.md › Applied result). */
export const appliedCompositions = d.optional(
  d.array(
    d.object({ composition_id: d.token, number: d.integer, effective_revision_id: d.token }),
    50,
  ),
);
