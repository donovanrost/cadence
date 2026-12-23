import type { MissionId, Scid } from "@/api/index.ts";
import { computed, type Ref } from "vue";
import { useRemoteQuery } from "@/api/index.ts";
import { useMissionInvalidation } from "@/live/index.ts";
import { formatClock, formatCount, formatRelative, plural, craftName } from "@/ui";
import { fetchAwaitingGo, type Group, type Preflight } from "../groups/api/index.ts";
import { goHoldReason } from "../groups/checks.ts";
import type { GroupEvent } from "../groups/show.ts";
import type { PersonName } from "../groups/words.ts";
import { cannotDecide, noGoAfter } from "./decision.ts";

/**
 * Mobile.md §3 "Your GO is requested" on the paged alarm view: the oldest request awaiting the
 * viewer's GO that targets this spacecraft, with its re-check and its HOLD acknowledgements. One
 * read answers it (QA-11701; `GET /command-groups/awaiting-go?target=scid:<n>`), so the block waits
 * for one round trip, not a list and then the request.
 */
export function useYourGo(missionId: Ref<MissionId>, scid: Ref<Scid | null>) {
  const found = useRemoteQuery(
    // A typed key (§12 A4; useRemoteQuery compares by value), so the MissionId stays one.
    computed(() => (scid.value === null ? null : { m: missionId.value, scid: scid.value })),
    (k, signal) => fetchAwaitingGo(k.m, k.scid, signal),
  );
  const answer = computed(() =>
    found.state.value.status === "ready" ? found.state.value.value : null,
  );
  const group = computed(() => answer.value?.group ?? null);
  const review = computed(() => answer.value?.review ?? null);
  const holds = computed(() => answer.value?.holds ?? null);
  const refetch = () => found.refetch();
  useMissionInvalidation(missionId, ["commanding"], refetch);
  return { group, review, holds, refetch };
}

export type YourGo = ReturnType<typeof useYourGo>;

/**
 * ux #237, lead's ruling: a target with no name doesn't block GO. The caution says how many across
 * the whole group (#1064: `targets_page.unnamed`, whatever the page), and Technical details lists
 * their exact ids from the targets read filtered to them (U25: ids live there, never in place of a
 * name).
 */
export function namelessLine(group: Group): string | null {
  const n = group.targets_page.unnamed;
  if (n <= 0) return null;
  return `This console can't show the name of ${formatCount(n)} target spacecraft. Check ${n === 1 ? "its id" : "their ids"} in Technical details before you give GO.`;
}

/** "Low power safe · 4 spacecraft", "Mira K. · T+12m", the release sentence and the stack lines. */
export function yourGoWords(group: Group, nameOf: PersonName, now: Date) {
  const nb = group.release?.not_before;
  return {
    // U102 (ux 11-20): never "SC"; "spacecraft" reads the same in the singular and the plural.
    // ux on #580: the count takes its thousands separator ("1,200 spacecraft").
    title: `${group.title} · ${formatCount(group.target_count)} spacecraft`,
    by: `${nameOf(group.requested_by.user_id)} · ${formatRelative(new Date(group.requested_at), now)}`,
    release: nb
      ? `Held until ${formatClock(new Date(nb))}Z, then each target at its next AOS.`
      : "Each target at its next AOS.",
    stack: [...group.commands]
      .sort((a, b) => a.position - b.position)
      .map(
        (c) =>
          `${String(c.position + 1).padStart(2, "0")} ${c.name ?? c.command_id}${
            c.argument_values_json.trim() === "{}" ? "" : ` ${c.argument_values_json}`
          }`,
      ),
    confirm: `Sign GO for ${plural(group.target_count, "target")} and ${plural(group.member_count, "uplink")}?`,
  };
}

/**
 * Why GO can't be signed from the phone, in words; null when it can. A HOLD that needs the
 * approver's note or a NO-GO the re-check found sends you to the full review instead.
 */
export function phoneGoBlocked(
  group: Group,
  review: Preflight | null,
  holds: readonly GroupEvent[] | null,
  viewerId: string,
  canApprove: boolean,
  nameOf: PersonName,
): string | null {
  const who = cannotDecide(group, viewerId, canApprove, nameOf);
  if (who) return who;
  if (!review || !holds) return "Re-checking before GO…";
  const name = (id: string) => craftName(group.targets.find((t) => t.spacecraft_id === id)?.name);
  return noGoAfter(review, new Set()) ?? goHoldReason(review, holds, {}, name);
}
