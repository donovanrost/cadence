import type { ScreenClass } from "./classes.ts";
import type { CrawlPersona } from "./personas.ts";

/**
 * The crawl's known findings: what fails today because of a finding in docs/qa/AUDIT.md, named at the
 * exact place (docs/qa/strategy.md, known findings). Strict and shrink-only, in the shape T1's `OVER_BUDGET` has:
 *
 * - the key is `{visit, persona, class, check}`: `visit` is the inventory id (the route name plus
 *   its enum variant, `ops.spacecraft[tab=history]`), `check` one of `judge.ts`'s check names, so a
 *   second, different failure of the same visit never hides behind the first;
 * - a numeric check passes while the value is at or under `ceiling` (the finding's worst value plus
 *   25%) and fails above it; when the value fits the target again the entry is `stale` and the
 *   visit fails until it is removed;
 * - a list check (`errors`, `rendering`, `fanout`, ...) lists the messages `match` covers; a message
 *   it does not cover is an offender, and an entry that covers nothing is `stale`;
 * - an entry for a visit that is not in the inventory fails the prepare step;
 * - an R node removes the entry with its fix; nobody adds one without a finding in docs/qa/AUDIT.md.
 *
 * Keyed findings: QA-1301 (the event log's response does not decode) and the timing findings AU2 records.
 */
export type CrawlKnown = Readonly<{
  /** `QA-<n>`, or `QA-MS<n>` for a finding the MS2 milestone recorded. */
  finding: `QA-${number}` | `QA-MS${number}`;
  visit: string;
  persona: CrawlPersona;
  class: ScreenClass;
  check: string;
  /** Numeric checks: the worst value the finding allows (value of the confirming run + 25%). */
  ceiling?: number;
  /** List checks: the messages this finding covers. */
  match?: RegExp;
  /**
   * The finding is a race: the same load passes on some runs (a late block that lands before the
   * paint it would shift). A pass is then no evidence of a fix, so the entry is never `stale`; the
   * ceiling and `match` still apply when it fails.
   */
  intermittent?: boolean;
  /** The viewport the entry is measured on; absent means the desktop crawl (1512x1000). */
  viewport?: "phone";
  /** The entry holds only on the aged mission (30 days of history); absent means every history. */
  history?: "aged";
}>;

/** The entries that apply to a run of this condition: `history: "aged"` entries only on the aged mission (BUG-ORCH-5). */
export const forCondition = (known: readonly CrawlKnown[], aged: boolean): readonly CrawlKnown[] =>
  known.filter((k) => k.history !== "aged" || aged);

/** The entries that apply to a crawl of this viewport; `history: "aged"` entries only on the aged mission. */
export const forViewport = (
  known: readonly CrawlKnown[],
  viewport: "desktop" | "phone",
  aged = false,
): readonly CrawlKnown[] =>
  forCondition(known, aged)
    .filter((k) => (k.viewport === "phone" ? "phone" : "desktop") === viewport)
    // On the aged mission the timings of every visit move with the load of the server (the first
    // audit's QA-2010 to QA-2017): an entry measured on the fresh seed is then never stale.
    .map((k) => (aged && k.history !== "aged" ? { ...k, intermittent: true } : k));

export const CRAWL_KNOWN: readonly CrawlKnown[] = [];

/** Ids of entries whose visit is not in the inventory (checked by crawl-prepare, which knows it whole). */
export function unknownVisits(
  known: readonly CrawlKnown[],
  inventory: readonly Readonly<{ id: string; persona: string }>[],
): CrawlKnown[] {
  return known.filter((k) => !inventory.some((v) => v.id === k.visit && v.persona === k.persona));
}
