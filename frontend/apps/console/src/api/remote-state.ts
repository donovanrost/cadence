import type { ApiError } from "./http.ts";

/**
 * Why a ready value is out of date (CLAUDE.md UI rule 4: stale is shown, never nominal).
 * - `refresh_failed`: a re-read after a good read failed (`at`); the old body stays.
 * - `no_heartbeat`: a live push went silent since `since` (the fleet, realtime.md heartbeat rule).
 */
export type Stale =
  | { reason: "refresh_failed"; error: ApiError; at: Date }
  | { reason: "no_heartbeat"; since: Date };

/**
 * Screen data lifecycle. `receivedAt` lets the UI show freshness and mark stale data.
 * `requestedAt` (useRemoteQuery): when this value's request started, so a screen can tell a read
 * asked for after some event from one already in flight then (#395). Absent: not known.
 * `stale`: ready, but the last refresh failed or the live push went silent; the value is the old one.
 */
export type RemoteState<T> =
  | { status: "loading" }
  | { status: "ready"; value: T; receivedAt: Date; requestedAt?: Date; stale?: Stale }
  | { status: "failed"; error: ApiError };
