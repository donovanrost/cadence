import { getCurrentInstance, getCurrentScope, inject, onScopeDispose, provide } from "vue";
import type { ApiError } from "@/api/http.ts";
import type {
  FailureDetail,
  FrameOutcome,
  ReadOutcome,
  ScreenScope,
  ScreenTracker,
} from "./tracker.ts";

const KEY = Symbol("screen-scope");

let active: ScreenTracker | null = null;

/** The tracker `installScreenTracking` created; null before it ran (unit tests of single screens). */
export const activeScreenTracker = () => active;
export const setActiveScreenTracker = (tracker: ScreenTracker | null) => {
  active = tracker;
};

export function provideScreenScope(scope: ScreenScope | null) {
  provide<ScreenScope | null>(KEY, scope);
}

/** The scope of the screen region this component renders in, or null (outside one, or outside a component). */
export function injectScreenScope(): ScreenScope | null {
  return getCurrentInstance() ? inject<ScreenScope | null>(KEY, null) : null;
}

/** The component's file name (`FleetScreen`): labels the pending list, never data. */
const labelOfInstance = () => getCurrentInstance()?.type.__name ?? "component";

export type ReadToken = (outcome: ReadOutcome, detail?: FailureDetail) => void;

/**
 * Reads counted for the screen-ready mark. `begin()` returns the token to settle (idempotent);
 * every token the component still holds is released when its scope ends, so a fetcher that ignores
 * its abort signal cannot hold the screen open.
 */
export function useScreenReads(): { begin: () => ReadToken; markStale: () => () => void } {
  const scope = injectScreenScope();
  const label = labelOfInstance();
  const held = new Set<ReadToken>();
  const stale = new Set<() => void>();
  if (scope && getCurrentScope())
    onScopeDispose(() => {
      for (const token of held) token("cancelled");
      for (const release of stale) release();
    });
  return {
    /** Holds the screen's mark at stale until the returned release runs (or the component ends). */
    markStale() {
      if (!scope) return () => undefined;
      const release = scope.markStale();
      const once = () => {
        stale.delete(once);
        release();
      };
      stale.add(once);
      return once;
    },
    begin() {
      if (!scope) return () => undefined;
      const done = scope.begin(label);
      const token: ReadToken = (outcome, detail) => {
        held.delete(token);
        done(outcome, detail);
      };
      held.add(token);
      return token;
    },
  };
}

/** One awaited first live frame (channel snapshot on subscribe), released on dispose too. */
export function useScreenFrames(): { begin: (label: string) => (outcome: FrameOutcome) => void } {
  const scope = injectScreenScope();
  const held = new Set<(outcome: FrameOutcome) => void>();
  if (scope && getCurrentScope())
    onScopeDispose(() => {
      for (const token of held) token("cancelled");
    });
  return {
    begin(label) {
      if (!scope) return () => undefined;
      const done = scope.beginFrame(label);
      const token = (outcome: FrameOutcome) => {
        held.delete(token);
        done(outcome);
      };
      held.add(token);
      return token;
    },
  };
}

/**
 * The kind and HTTP status of a failed read for the screen mark; never the message. Typed refusals
 * do not carry their status, but each is exactly one status, so it is read from the kind (a 400,
 * 413, 422 or 429 are all `invalid`, a malformed body has none: both stay 0, "no single status").
 */
export function failureOf(error: ApiError): FailureDetail {
  switch (error.kind) {
    case "unavailable":
      return { kind: error.kind, status: error.status };
    case "unauthenticated":
      return { kind: error.kind, status: 401 };
    case "forbidden":
      return { kind: error.kind, status: 403 };
    case "not_found":
      return { kind: error.kind, status: 404 };
    case "conflict":
      return { kind: error.kind, status: 409 };
    case "invalid":
    case "malformed":
      return { kind: error.kind, status: 0 };
  }
}
