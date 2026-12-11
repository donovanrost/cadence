import { type RevisionSpacecraft, usesValues } from "./api/index.ts";

type Use = (typeof usesValues)[number];

const USE_WORDS: Readonly<Record<Use, string>> = {
  saved: "Saved configuration",
  active: "Running",
};

/**
 * "Running · Saved configuration": what uses it, by the craft's own configurations. An unknown use
 * (`known` decodes it as "unrecognized") says only that it's used.
 */
export function usesText(row: RevisionSpacecraft): string {
  const words = [...row.uses]
    .sort((a, b) => (a === "active" ? -1 : b === "active" ? 1 : 0))
    .map((u) => (u === "unrecognized" ? "Used" : USE_WORDS[u]));
  return [...new Set(words)].join(" · ");
}

/** "v3"; "No saved configuration" when the craft has none (it can still run the revision). */
export const versionText = (row: RevisionSpacecraft) =>
  row.configuration_version === null ? "No saved configuration" : `v${row.configuration_version}`;
