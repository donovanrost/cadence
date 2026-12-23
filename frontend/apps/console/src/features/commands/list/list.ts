import { COMMAND_TABS, type CommandTab, type TabCounts } from "../groups/api/index.ts";

/**
 * Commands (IA rail 04): requests grouped by state. The tabs are the server's: it says which
 * request is in which tab and how many each holds (`TabCounts`), so a count, the headline and
 * "Nothing awaits your GO" never come from the pages loaded so far. `?awaiting=me` is the GO-poll
 * entry from Now and Mobile.
 */
export { COMMAND_TABS, type CommandTab };

export const TAB_LABELS: Readonly<Record<CommandTab, string>> = {
  awaiting: "Awaiting your GO",
  pending: "Waiting for a GO",
  queued: "Released",
  closed: "Closed",
};

/** What an empty tab says, once the server's count for it is 0. */
const EMPTY: Readonly<Record<CommandTab, string>> = {
  awaiting: "Nothing awaits your GO.",
  pending: "No requests are waiting for a GO.",
  queued: "No released requests.",
  closed: "Nothing closed yet.",
};

/**
 * The headline from the server's counts. Without counts (loading, a refresh that failed, the link
 * down) it claims nothing: "No requests waiting" is said only from a count of 0.
 */
export function headlineOf(counts: TabCounts | null): string {
  if (!counts) return "Commands";
  if (counts.awaiting) return `${counts.awaiting} await your GO`;
  return counts.pending ? `${counts.pending} waiting for a GO` : "No requests waiting";
}

/**
 * What a tab with no rows says: that it is empty only when the server counted 0 in it; otherwise
 * that it can't be confirmed (counts missing, or rows and count disagree).
 */
export function emptyTabLine(tab: CommandTab, counts: TabCounts | null): string {
  return counts?.[tab] === 0 ? EMPTY[tab] : "Can't confirm what this tab holds right now.";
}

/** `?awaiting=me` maps to the first tab; `?tab=` picks the others. */
export function tabFromQuery(query: Readonly<Record<string, unknown>>): CommandTab {
  if (query.awaiting === "me") return "awaiting";
  const t = query.tab;
  const tab = COMMAND_TABS.find((candidate) => candidate === t);
  return tab !== undefined && tab !== "awaiting" ? tab : "pending";
}
