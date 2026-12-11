import { getCurrentScope, onScopeDispose } from "vue";

/** One restartable timer: `run` replaces any pending call, `cancel` drops it. */
export type Debouncer = Readonly<{
  run: (fn: () => void) => void;
  cancel: () => void;
  /** True from `run` until the call fires or is cancelled. */
  pending: () => boolean;
}>;

/** The timer without Vue; owners that aren't components call `cancel` themselves on teardown. */
export function createDebouncer(ms: number): Debouncer {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const cancel = () => {
    clearTimeout(timer);
    timer = undefined;
  };
  return {
    run(fn) {
      clearTimeout(timer);
      timer = setTimeout(() => {
        timer = undefined;
        fn();
      }, ms);
    },
    cancel,
    pending: () => timer !== undefined,
  };
}

/** A debouncer that cancels itself when the component or effect scope ends. */
export function useDebounce(ms: number): Debouncer {
  const debouncer = createDebouncer(ms);
  if (getCurrentScope()) onScopeDispose(debouncer.cancel);
  return debouncer;
}
