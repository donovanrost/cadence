import type { KnownRendering } from "./rendering-sweep.ts";

/**
 * Rendering faults the sweep hits today, each tied to a finding in docs/qa/AUDIT.md. Strict: a test that
 * names an entry fails when the sweep no longer finds it, so the list only shrinks (an R node removes
 * the entry with its fix). Nothing is added without a finding.
 *
 * A `decode-failure` hit is always a server or console contract break, never acceptable: every hit
 * in the suite or the crawl is a keyed entry here, and a new one gets its own finding.
 */
export const KNOWN_RENDERING: readonly KnownRendering[] = [];
