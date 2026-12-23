import type { Page } from "@playwright/test";

/**
 * The rendering sweep (qa B2, DEC-D1-1): after a screen is shown, nothing a person can read may
 * contain a value that leaked out of the code. It looks at the visible text and at the attributes
 * people read (`aria-label`, `title`, `placeholder`, the document title). The e2e auto fixture runs it
 * after every test and the crawler (D2b) calls `renderingSweep(page)` per visit.
 *
 * Each pattern uses lookarounds, not `\b`, so that code-like neighbours (`undefined_state`,
 * `foo.null`) and real words (`Nanette`, `Nullarbor`, `nullable` in prose) do not match.
 */

export type SweepPattern = Readonly<{ name: string; source: string; flags: string }>;

export const SWEEP_PATTERNS: readonly SweepPattern[] = [
  { name: "object-object", source: String.raw`\[object Object\]`, flags: "" },
  // Lower case, or upper case where CSS upper-cases a label and innerText follows it (`NULL`). A
  // capitalised "Undefined" or "Null" is an ordinary word at the start of a sentence.
  {
    name: "undefined",
    source: String.raw`(?<![\w$.-])(?:undefined|UNDEFINED)(?![\w$-])`,
    flags: "",
  },
  { name: "null", source: String.raw`(?<![\w$.-])(?:null|NULL)(?![\w$-])`, flags: "" },
  // `NaN-NaN`, `T+NaN`, `NaNs`, `NaN B`, `NaNZ`: a capital N, a, capital N and not a longer word.
  { name: "nan", source: String.raw`(?<![A-Za-z])NaN(?![a-z][A-Za-z])`, flags: "" },
  { name: "invalid-date", source: String.raw`Invalid Date`, flags: "" },
  // Also `-Infinity` and `Infinityh` (a unit glued on by a formatter).
  { name: "infinity", source: String.raw`(?<![A-Za-z])Infinity(?![a-z][A-Za-z])`, flags: "" },
  // The epoch printed for a missing instant (QA-2501).
  { name: "epoch", source: String.raw`(?<!\d)1970-01-01(?!\d)`, flags: "" },
  // A countdown of 5+ digits of days is the epoch-relative `T+20749d` of a null time (QA-2501).
  { name: "epoch-countdown", source: String.raw`\bT[+−-]\d{5,}d`, flags: "" },
  // The console's callout for a response it cannot decode (api/http.ts). Always a server or console
  // contract break, never an acceptable state, so a hit is a finding (QA-1301 is the known one).
  {
    name: "decode-failure",
    source: String.raw`The server sent data this console does not understand`,
    flags: "",
  },
];

export type SweepSurface = "text" | "aria-label" | "title" | "placeholder" | "document-title";

export type SweepHit = Readonly<{
  pattern: string;
  surface: SweepSurface;
  /** The match with up to 24 characters of context either side. */
  snippet: string;
}>;

const CONTEXT = 24;

/** The matcher, runnable in Node (unit tests) and, via its sources, in the page. */
export function findInText(text: string, surface: SweepSurface): SweepHit[] {
  const hits: SweepHit[] = [];
  for (const pattern of SWEEP_PATTERNS) {
    const re = new RegExp(pattern.source, `${pattern.flags}g`);
    for (const match of text.matchAll(re)) {
      const from = Math.max(0, match.index - CONTEXT);
      const snippet = text
        .slice(from, match.index + match[0].length + CONTEXT)
        .replace(/\s+/g, " ")
        .trim();
      hits.push({ pattern: pattern.name, surface, snippet });
    }
  }
  return hits;
}

/**
 * Runs inside the page. A single regex over `innerText` (visible text only, one layout) decides if
 * the slower per-surface pass is needed, so a clean page costs a few milliseconds.
 */
function collectInPage(patterns: readonly SweepPattern[]) {
  const res = patterns.map((p) => ({ name: p.name, re: new RegExp(p.source, `${p.flags}g`) }));
  const context = 24;
  const hits: { pattern: string; surface: string; snippet: string }[] = [];
  const scan = (text: string, surface: string) => {
    for (const { name, re } of res) {
      re.lastIndex = 0;
      for (const match of text.matchAll(re)) {
        const from = Math.max(0, match.index - context);
        const snippet = text
          .slice(from, match.index + match[0].length + context)
          .replace(/\s+/g, " ")
          .trim();
        hits.push({ pattern: name, surface, snippet });
      }
    }
  };
  scan(document.body.innerText, "text");
  scan(document.title, "document-title");
  for (const attribute of ["aria-label", "title", "placeholder"]) {
    for (const element of document.querySelectorAll(`[${attribute}]`)) {
      if (element.closest("template") !== null) continue;
      const value = element.getAttribute(attribute);
      if (value) scan(value, attribute);
    }
  }
  return hits;
}

/** Findings the sweep is known to hit today: strict and keyed (docs/qa/strategy.md, known findings). */
export type KnownRendering = Readonly<{
  /** The finding id in docs/qa/AUDIT.md. */
  finding: string;
  /** The spec file's basename and the test's title (the full title, as `testInfo.title`). */
  file: string;
  title: string;
  /** The pattern name that fires, and optionally text the snippet must contain. */
  pattern: string;
  contains?: string;
}>;

export async function renderingSweep(page: Page): Promise<SweepHit[]> {
  if (page.isClosed() || page.url() === "about:blank") return [];
  return page.evaluate(collectInPage, SWEEP_PATTERNS) as Promise<SweepHit[]>;
}

export function formatHits(hits: readonly SweepHit[], url: string): string[] {
  return hits.map((hit) => `${hit.pattern} in ${hit.surface} at ${url}: "${hit.snippet}"`);
}

/**
 * Splits hits into the ones a known finding covers and the rest, and lists the known findings that
 * did not reproduce (the product started passing: the entry must go).
 */
export function applyKnown(
  hits: readonly SweepHit[],
  known: readonly KnownRendering[],
): { unexpected: SweepHit[]; stale: KnownRendering[] } {
  const covered = new Set<SweepHit>();
  const stale: KnownRendering[] = [];
  for (const entry of known) {
    const matching = hits.filter(
      (hit) =>
        hit.pattern === entry.pattern &&
        (entry.contains === undefined || hit.snippet.includes(entry.contains)),
    );
    if (matching.length === 0) stale.push(entry);
    for (const hit of matching) covered.add(hit);
  }
  return { unexpected: hits.filter((hit) => !covered.has(hit)), stale };
}
