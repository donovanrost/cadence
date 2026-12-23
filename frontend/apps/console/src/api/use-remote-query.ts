import {
  onScopeDispose,
  shallowRef,
  toValue,
  watch,
  type MaybeRefOrGetter,
  type ShallowRef,
} from "vue";
import type { ApiResult } from "./http.ts";
import { failureOf, useScreenReads } from "@/observability/screen/scope.ts";
import { READ_TIMEOUT_MS, type ApiError } from "./http.ts";
import type { RemoteState } from "./remote-state.ts";

/**
 * A refetch finding a same-key read in flight longer than this supersedes it instead of waiting
 * (QA-2413). The timeout in `request` settles every normal read first; this is for a fetcher that
 * ignores its signal or doesn't use `request`.
 */
export const IN_FLIGHT_MAX_AGE_MS = READ_TIMEOUT_MS + 10_000;

/** A failed re-read keeps the old body only when the thing may still be there: the server or link failed. */
const keepsBody = (error: ApiError) => error.kind === "unavailable" || error.kind === "malformed";

/**
 * Owns one remote read: fetches when `key` changes (null pauses), aborts the previous request,
 * ignores stale responses, and keeps showing the last value while a refetch is in flight
 * (refetches never flash back to loading). A refetch while a read of the same key is in flight
 * doesn't abort it: it asks for one more read when that one lands (qa 11-14: invalidations at
 * ~1/s against ~1.5 s reads aborted every read, so the plan screen never settled). Aborts on scope dispose. Keys compare by value (a
 * stable JSON signature), so callers pass typed object keys and the fetcher gets them back as
 * they are: no stringify-and-parse round trip (typing plan §12 A4).
 *
 *   const { state, refetch } = useRemoteQuery(
 *     () => scope.value.mission.id,
 *     (missionId, signal) => fetchFleet(missionId, signal),
 *   );
 */
export function useRemoteQuery<K, T>(
  key: MaybeRefOrGetter<K | null>,
  fetcher: (key: K, signal: AbortSignal) => Promise<ApiResult<T>>,
): { state: Readonly<ShallowRef<RemoteState<T>>>; refetch: () => void } {
  const state = shallowRef<RemoteState<T>>({ status: "loading" });
  let controller: AbortController | null = null;
  let generation = 0;
  /** The signature of the read in flight, and whether a refetch arrived during it. */
  let inFlight: string | null = null;
  let inFlightSince = 0;
  let again = false;
  const reads = useScreenReads();
  /** The tracker's stale hold while this query shows a stale value. */
  let release: (() => void) | null = null;
  const settle = (next: RemoteState<T>) => {
    state.value = next;
    const stale = next.status === "ready" && next.stale !== undefined;
    if (stale && release === null) release = reads.markStale();
    if (!stale && release !== null) {
      release();
      release = null;
    }
  };
  /** A failed read: after a good read of this key the body stays, with the stale word. */
  const failed = (error: ApiError): RemoteState<T> => {
    const before = state.value;
    return before.status === "ready" && keepsBody(error)
      ? { ...before, stale: { reason: "refresh_failed", error, at: new Date() } }
      : { status: "failed", error };
  };

  async function run(current: K, keepValue: boolean) {
    controller?.abort();
    const mine = new AbortController();
    controller = mine;
    const id = ++generation;
    inFlight = JSON.stringify(current);
    inFlightSince = Date.now();
    again = false;
    if (!keepValue || state.value.status !== "ready") settle({ status: "loading" });
    const requestedAt = new Date();
    const done = reads.begin();
    let outcome: "ok" | "failed" | "cancelled" = "cancelled";
    let detail: { kind: string; status: number } | undefined;
    try {
      const result = await fetcher(current, mine.signal);
      if (id !== generation) return;
      outcome = result.ok ? "ok" : "failed";
      if (!result.ok) detail = failureOf(result.error);
      settle(
        result.ok
          ? { status: "ready", value: result.value, receivedAt: new Date(), requestedAt }
          : failed(result.error),
      );
    } catch (error) {
      if (mine.signal.aborted || id !== generation) return;
      outcome = "failed";
      detail = { kind: "unavailable", status: 0 };
      settle(
        failed({
          kind: "unavailable",
          status: 0,
          message: error instanceof Error ? error.message : "Request failed",
        }),
      );
    } finally {
      done(outcome, detail);
      if (id === generation) {
        inFlight = null;
        if (again) void run(current, true).catch(() => undefined);
      }
    }
  }

  // A new object with the same contents is the same key: watch its signature, not its identity.
  const signature = () => {
    const current = toValue(key);
    return current === null ? null : JSON.stringify(current);
  };
  watch(
    signature,
    (sig, previous) => {
      const current = toValue(key);
      if (sig === null || current === null) {
        controller?.abort();
        generation += 1;
        settle({ status: "loading" });
        return;
      }
      void run(current, previous === sig).catch(() => undefined);
    },
    { immediate: true },
  );

  onScopeDispose(() => {
    generation += 1;
    controller?.abort();
    release?.();
    release = null;
  });

  return {
    state,
    refetch: () => {
      const current = toValue(key);
      if (current === null) return;
      const young = Date.now() - inFlightSince <= IN_FLIGHT_MAX_AGE_MS;
      if (inFlight !== null && inFlight === JSON.stringify(current) && young) again = true;
      else void run(current, true).catch(() => undefined);
    },
  };
}
