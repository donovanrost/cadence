import {
  computed,
  getCurrentScope,
  onScopeDispose,
  readonly,
  ref,
  watchEffect,
  type Ref,
} from "vue";
import type { ScreenScope } from "./tracker.ts";

/**
 * How long a region's reads must stay quiet before it counts as settled. A read that chains off
 * another (a form's schema after the record, a credential list after the transport) starts in the
 * next tick, well inside this.
 */
export const SETTLE_QUIET_MS = 60;

export type SettleGate = Readonly<{
  /** True once the zone's reads were quiet for `SETTLE_QUIET_MS`; stays true (never hides content again). */
  settled: Readonly<Ref<boolean>>;
  /** Holds the gate until the returned release runs (idempotent). */
  hold: () => () => void;
}>;

/**
 * QA-2002: a block that arrives late above settled content pushes it down (CLS 0.12 to 0.66). A
 * screen with a form or detail above a list wraps the form in a `SettleZone` and hides the list
 * (`v-show`) until the gate settles, so the list appears once, below its final neighbour. The
 * gate latches: a later refetch never takes the list away again.
 */
export function createSettleGate(quietMs: number = SETTLE_QUIET_MS): SettleGate {
  const settled = ref(false);
  let holds = 0;
  let timer: ReturnType<typeof setTimeout> | null = null;
  const arm = () => {
    if (settled.value || holds > 0 || timer !== null) return;
    timer = setTimeout(() => {
      timer = null;
      if (holds === 0) settled.value = true;
    }, quietMs);
  };
  arm();
  return {
    settled: readonly(settled),
    hold() {
      holds += 1;
      if (timer !== null) {
        clearTimeout(timer);
        timer = null;
      }
      let released = false;
      return () => {
        if (released) return;
        released = true;
        holds -= 1;
        arm();
      };
    },
  };
}

/** Holds `gate` while `pending()` is true: for a read the zone cannot see (the screen's own). */
export function holdWhile(gate: SettleGate, pending: () => boolean) {
  let release: (() => void) | null = null;
  watchEffect(() => {
    const wanted = pending();
    if (wanted && release === null) release = gate.hold();
    else if (!wanted && release !== null) {
      release();
      release = null;
    }
  });
  if (getCurrentScope()) onScopeDispose(() => release?.());
}

/**
 * The scope the zone's descendants read through: every read they begin also holds the gate, and
 * still counts for the screen-ready mark when there is a parent scope.
 */
export function zoneScope(parent: ScreenScope | null, gate: SettleGate): ScreenScope {
  return {
    begin(label) {
      const release = gate.hold();
      const done = parent?.begin(label);
      return (outcome, detail) => {
        done?.(outcome, detail);
        release();
      };
    },
    beginFrame: (label) => parent?.beginFrame(label) ?? (() => undefined),
    markStale: () => parent?.markStale() ?? (() => undefined),
  };
}

/**
 * A stack of sections that each load on their own (a summary, a daily panel, a list): section i
 * is drawn once every section above it has loaded, so a late section never pushes a drawn one
 * down. Returns, per section, whether to draw it (`v-show`). A section that fails counts as
 * loaded (its failure is drawn in place).
 */
export function useRevealOrder(loading: readonly (() => boolean)[]): readonly Ref<boolean>[] {
  const gates = loading.map((pending) => {
    // One macrotask is enough here: these reads belong to the screen, nothing chains off them.
    const gate = createSettleGate(0);
    holdWhile(gate, pending);
    return gate;
  });
  return gates.map((_, index) => {
    const shown = computed(() => gates.slice(0, index).every((gate) => gate.settled.value));
    return shown;
  });
}
