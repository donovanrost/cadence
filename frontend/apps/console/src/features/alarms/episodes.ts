import type { PointId } from "@/api/index.ts";
import type { Decoded, SpacecraftId } from "@/api/index.ts";
import { episode, episodeEventReader } from "./api/index.ts";
export type Episode = Decoded<typeof episode>;
export type EpisodeEvent = Decoded<typeof episodeEventReader>;

export const ALARM_PERMISSIONS = ["alarm.acknowledge", "alarm.assign"] as const;

/**
 * The active episode behind a limit alarm row: same spacecraft and point. `null` for the spacecraft
 * when the list is already one craft's (a read by SCID, R94): the point alone then matches.
 */
export function episodeFor(
  episodes: readonly Episode[],
  spacecraftId: SpacecraftId | null,
  pointId: PointId,
) {
  return (
    episodes.find(
      (e) =>
        e.status !== "cleared" &&
        (spacecraftId === null || e.spacecraft_id === spacecraftId) &&
        e.point.id === pointId,
    ) ?? null
  );
}
