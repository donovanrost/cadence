/**
 * The fleet push's heartbeat rule (docs/apogee/api/realtime.md): a tick every 10 s always pushes,
 * and a server that can't read the fleet pushes nothing, ticks included, so silence means the
 * snapshot is stale. 25 s is two missed ticks plus 5 s for a tick that is late because the shared
 * fleet read ran long; one missed tick is jitter.
 */
export const FLEET_HEARTBEAT_STALE_MS = 25_000;
/** How often the silence is checked (the socket's own heal cadence), so detection takes at most 30 s. */
export const FLEET_HEARTBEAT_CHECK_MS = 5_000;

/** True when the last push at `at` is older than `limitMs` at `now` (epoch milliseconds). */
export function isSilent(
  at: Date,
  now: number,
  limitMs: number = FLEET_HEARTBEAT_STALE_MS,
): boolean {
  return now - at.getTime() > limitMs;
}
