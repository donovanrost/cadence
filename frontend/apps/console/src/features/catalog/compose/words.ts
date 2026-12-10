import { isKnown, type ApiError, type Unrecognized } from "@/api/index.ts";
import { formatCount, plural, type OpState } from "@/ui";
import type {
  CatalogRevisionRef,
  CompositionApproval,
  CompositionRow,
  IdentityKind,
} from "./api.ts";
import type { CompositionCheck, CompositionFieldCode, CompositionFieldError } from "./findings.ts";
import { MAX_CATALOGS, MAX_PLACE_SEGMENTS, placeText, TOP } from "./place.ts";

/**
 * D4 (#545) words, keyed by the contract's vocabularies (setup.md › Mission compositions). On
 * screen a composition is made of catalogs, each at a place; never "layer", "mount", "effective
 * revision" or "lineage" (U108, U109). A catalog leads with its database's name, as Made of does.
 */

/**
 * `Bus catalog rev 4`; `catalog rev 4` when the database has no name; "a catalog Cadence can't
 * name" when no catalog revision names it (#1278), never an id.
 */
export const catalogName = (r: CatalogRevisionRef | null) =>
  r === null
    ? "a catalog Cadence can't name"
    : `${r.database.name ? `${r.database.name} catalog` : "catalog"} rev ${r.number}`;

/** A place in a sentence: `payload/eps`, or "the top". */
export const placeInSentence = (mount: string) => (mount === TOP ? "the top" : placeText(mount));

/** The Place cell: the top says its names stay as they are. */
export const placeCell = (mount: string) =>
  mount === TOP ? "At the top · its names stay as they are" : placeText(mount);

/** Names a draft's catalogs by id, for findings that carry only the id. */
export type CatalogNames = (layerId: string) => string | null;
const named = (names: CatalogNames, layerId: string) => names(layerId) ?? "a catalog";
const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1);

/** A NO-GO or HOLD in words. Each says what blocks and what the person can do. */
export function checkWords(c: CompositionCheck, names: CatalogNames): string {
  switch (c.reason) {
    case "mm_mount_collision": {
      const d = c.details;
      const who = named(names, d.layer);
      const at = placeInSentence(d.mount);
      return d.against.kind === "layer"
        ? `${cap(who)} at ${at} overlaps ${catalogName(d.against.catalog_revision)} at ${placeInSentence(d.against.mount)}. Give one of them a place that doesn't contain the other.`
        : `${cap(who)} at ${at} clashes with the name ${d.against.name} in ${catalogName(d.against.catalog_revision)}, which sits at the top. Choose another place.`;
    }
    case "mm_rekey": {
      const d = c.details;
      return `Moving ${named(names, d.layer)} from ${placeInSentence(d.from)} to ${placeInSentence(d.to)} renames ${plural(d.identities_count, "name")} used by ${plural(d.compositions_count, "composition")} in use. Dashboards, alarms and limits that use the old names don't follow.`;
    }
    case "mm_compile_no_go":
      return c.details.layer === null
        ? "Cadence can't build a model from this combination of catalogs. Change the catalogs or their places."
        : `Cadence can't build a model with ${named(names, c.details.layer)} in this combination. Change its place, or remove it.`;
    case "unreadable":
      return (
        c.sentence ?? "Cadence found a problem with this combination that this console can't show."
      );
  }
}

/** Whether a finding stops staging (NO-GO) or waits for an acknowledgement (HOLD). */
export const checkVerdict = (c: CompositionCheck): "no_go" | "hold" =>
  c.reason === "mm_rekey" ? "hold" : "no_go";

/** The nth catalog of the draft, by name when the caller knows it. */
const nth = (names: (index: number) => string | null, index: number | undefined) =>
  index === undefined ? "A catalog" : cap(names(index) ?? `catalog ${index + 1}`);

const FIELD_WORDS: Readonly<
  Record<
    CompositionFieldCode,
    (e: CompositionFieldError, names: (index: number) => string | null) => string
  >
> = {
  composition_too_many_catalogs: (e) =>
    `A composition holds at most ${e.details.max ?? MAX_CATALOGS} catalogs. Remove one.`,
  composition_empty: () => "Add at least one catalog.",
  mount_invalid: (e, n) =>
    `${nth(n, e.details.index)}'s place isn't a path Cadence accepts: names made of letters, digits, - and _, separated by /.`,
  mount_too_deep: (e, n) =>
    `${nth(n, e.details.index)}'s place is more than ${e.details.max ?? MAX_PLACE_SEGMENTS} levels deep.`,
  primary_mount_taken: (e, n) =>
    `${nth(n, e.details.index)} is at the top too. Only one catalog sits at the top: give this one a place.`,
  composition_layer_unknown: (e, n) =>
    `${nth(n, e.details.index)} isn't an imported catalog of this mission any more. Remove it.`,
  composition_layer_repeated: (e, n) =>
    `${nth(n, e.details.index)} is in the list twice. Remove one.`,
  composition_exists: (e) =>
    e.details.number === undefined
      ? "This combination already exists: the same catalogs at the same places."
      : `That's composition ${e.details.number}: the same catalogs at the same places.`,
};

/** A field error in words; a code this console doesn't know keeps the server's sentence. */
export function fieldErrorWords(
  e: CompositionFieldError,
  names: (index: number) => string | null,
): string {
  return e.code === null ? e.message : FIELD_WORDS[e.code](e, names);
}

/** A stage or check refused for want of the compose token (403 config_compose_forbidden). */
export const COMPOSE_FORBIDDEN =
  "Only mission managers can choose a combination of catalogs. Nothing was staged.";

/** Why a composition read failed, by its documented answers; null for the generic words. */
export function readFailureWords(error: ApiError): string | null {
  if (error.kind === "forbidden")
    return "You need to be able to stage configuration changes to see the mission's catalogs and compositions.";
  if (!("code" in error)) return null;
  switch (error.code) {
    case "invalid_cursor":
      return "The list changed while it was being paged. It starts again from the top.";
    case "composition_not_found":
      return "That composition isn't in this mission.";
    case "layer_not_found":
      return "That catalog isn't imported in this mission any more.";
    default:
      return null;
  }
}

export const IDENTITY_KIND_WORDS: Readonly<Record<IdentityKind, string>> = {
  parameter: "Point",
  container: "Container",
  command: "Command",
  algorithm: "Algorithm",
  monitoring_policy: "Monitoring rule",
  parameter_type: "Point type",
  command_type: "Command type",
  unit: "Unit",
};
export const identityKindWord = (k: IdentityKind | Unrecognized) =>
  isKnown(k) ? IDENTITY_KIND_WORDS[k] : cap(k.unrecognized.replaceAll("_", " "));

const APPROVAL: Readonly<Record<CompositionApproval, { state: OpState; word: string }>> = {
  approved: { state: "nominal", word: "Approved" },
  pending: { state: "caution", word: "Waiting for approval" },
  rejected: { state: "crit", word: "Rejected" },
  withdrawn: { state: "off", word: "Approval withdrawn" },
};
export const approvalView = (a: CompositionApproval | Unrecognized) =>
  isKnown(a) ? APPROVAL[a] : { state: "neutral" as const, word: cap(a.unrecognized) };

/** `Composition 4` with its catalog count, for a starting-point choice. */
export const compositionChoiceLabel = (c: CompositionRow) =>
  `Composition ${c.number} · ${plural(c.imported_layers.length, "catalog")}`;

/** "1,240 names" for the re-key sheet's footer total. */
export const namesCount = (n: number) => `${formatCount(n)} ${n === 1 ? "name" : "names"}`;
