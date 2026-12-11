import type { PointId } from "@/api/index.ts";
import type { Decoded, SpacecraftId } from "@/api/index.ts";
import { episode, episodeEventReader } from "./api/index.ts";
export type Episode = Decoded<typeof episode>;
export type EpisodeEvent = Decoded<typeof episodeEventReader>;

export const ALARM_PERMISSIONS = ["alarm.acknowledge", "alarm.assign"] as const;

/** The active episode behind a limit alarm row: same spacecraft and point. */
export function episodeFor(
  episodes: readonly Episode[],
  spacecraftId: SpacecraftId,
  pointId: PointId,
) {
  return (
    episodes.find(
      (e) => e.status !== "cleared" && e.spacecraft_id === spacecraftId && e.point.id === pointId,
    ) ?? null
  );
}
