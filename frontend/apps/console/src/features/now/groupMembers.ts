import type { RouteLocationRaw } from "vue-router";
import { craftLabel, formatCount, plural } from "@/ui";
import type { Member, ServerItem } from "./actionQueueReader.ts";
import type { QueueItem } from "./queue.ts";

/**
 * A grouped item (stale craft of a plane, craft never heard) names how many spacecraft it is
 * about, `member_count`, and a first page of them (ops.md `member_count`). The rest are the Fleet
 * screen filtered by state: a paged read, never part of the queue (CLAUDE.md UI rule 7).
 */

/** "312 spacecraft" from the group's total, never from the page it carries. */
export const groupCount = (item: ServerItem): string =>
  plural(item.member_count, "spacecraft", "spacecraft");

/** "EARENDIL-312 (SCID 312), … and 300 more": the page's first few, then what is not named. */
export function groupNames(item: ServerItem, max = 4): string {
  const shown = item.spacecraft.slice(0, max).map((m) => craftLabel(m, "sentence"));
  const more = item.member_count - shown.length;
  return more > 0 ? `${shown.join(", ")} and ${formatCount(more)} more` : shown.join(", ");
}

/**
 * The group's sheet: the first page as Name + SCID rows, each to the spacecraft, and the way to
 * all of them (`more`), the Fleet screen with the group's filter.
 */
export function groupList(
  item: ServerItem,
  title: string,
  all: RouteLocationRaw,
  investigate: (m: Member) => RouteLocationRaw,
): NonNullable<QueueItem["list"]> {
  const hidden = item.member_count - item.spacecraft.length;
  return {
    title,
    rows: item.spacecraft.map((m) => ({
      key: m.id,
      text: craftLabel(m),
      detail: null,
      to: investigate(m),
    })),
    more: {
      label: hidden > 0 ? `Show all ${formatCount(item.member_count)} in Fleet` : `Show in Fleet`,
      to: all,
    },
  };
}
