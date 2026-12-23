import type { MissionId } from "@/api/index.ts";
import { decoders as d, requestWithMeta, type ApiResult, type Decoded } from "@/api/index.ts";

/**
 * The groups whose commands are still queued, under the pass each waits on (R80, QA-5501):
 * `GET /missions/:mission_id/command-groups/waiting`. No delivery progress; at most 100 groups.
 */
const waitingGroup = d.object({
  id: d.token,
  title: d.string,
  command_count: d.integer,
});

const waitingPass = d.object({
  reservation_id: d.token,
  // bound: the waiting read takes at most 100 groups (apps/cadence_web/lib/cadence_web/console/commanding/command_group_controller.ex:200)
  groups: d.array(waitingGroup, 100),
});

const waitingList = d.object({
  // bound: the waiting read takes at most 100 groups, one pass at least each (command_group_controller.ex:200)
  passes: d.array(waitingPass, 100),
  /** Groups with commands queued and no pass yet (a hand-started contact with nothing booked). */
  // bound: the waiting read takes at most 100 groups (command_group_controller.ex:200)
  unplaced: d.array(waitingGroup, 100),
});
const waitingMeta = d.object({ groups: d.integer, more: d.boolean });

export type WaitingGroup = Decoded<typeof waitingGroup>;
export type WaitingPass = Decoded<typeof waitingPass>;
export type WaitingGroups = Readonly<{
  passes: readonly WaitingPass[];
  unplaced: readonly WaitingGroup[];
  /** True when the server cut the list at its 100 newest groups. */
  more: boolean;
}>;

export async function fetchWaitingGroups(
  missionId: MissionId,
  signal?: AbortSignal,
): Promise<ApiResult<WaitingGroups>> {
  const r = await requestWithMeta(
    `/missions/${encodeURIComponent(missionId)}/command-groups/waiting`,
    waitingList,
    waitingMeta,
    signal ? { signal } : {},
  );
  return r.ok
    ? {
        ok: true,
        value: {
          passes: r.value.value.passes,
          unplaced: r.value.value.unplaced,
          more: r.value.meta.more,
        },
      }
    : r;
}
