import { computed, getCurrentScope, onScopeDispose, type Ref } from "vue";
import type { MissionId } from "@/api/ids.ts";
import { coalesce } from "./coalesce.ts";
import { joinTick } from "./tick.ts";
import { invalidateHint, type InvalidateHint } from "./invalidateHint.ts";
import { useChannelEvent } from "./useChannelEvent.ts";

export const missionResources = [
  // L10 (plans/activations.md): app activation requests created or decided.
  "activations",
  "alarms",
  "attention",
  "catalog",
  "commanding",
  "configuration",
  "contact_plans",
  "contacts",
  "dashboards",
  "data_sources",
  // R93: a data-source run (provisioning, backend lifecycle) changed state.
  "data_source_runs",
  "events",
  "limits",
  "pass_results",
  // #1211 (#1238): protocol anomalies written, relay refusals among them (realtime.md).
  "protocol_anomalies",
  // #891: a finished pass-prediction recompute (predicted-passes.md, Live updates).
  "predicted_passes",
  // #972: provider rows, their ephemeris counts and member lists (setup.md, Live).
  "providers",
  // R113: a requirement, template or the active fleet planning policy changed.
  "planning_setup",
  "settings",
  "spacecraft",
  "stations",
  "telemetry",
] as const;
export type MissionResource = (typeof missionResources)[number];

/** The default coalescing window: at most 30 refetches a minute per screen (R48 design, section 4). */
export const defaultThrottleMs = 2000;

/**
 * What a screen shows, as the ids a scoped hint is matched against. `null` (or no getter) means
 * the screen reads an aggregate over the whole mission, which every hint reaches. An array reads
 * only those ids: a hint scoped to other ids is skipped, an unscoped hint still reaches it.
 */
export type HintFocus = Readonly<{
  spacecraftIds?: () => readonly string[] | null;
  commandGroupIds?: () => readonly string[] | null;
}>;

/**
 * Does this hint concern what the screen shows? A resource with no `scopes` entry is unscoped and
 * touches everything that depends on it (realtime.md, rule 1); a scoped one touches the screen
 * when it names a spacecraft or command group the screen shows, or the screen shows an aggregate.
 */
export function hintTouches(
  hint: InvalidateHint,
  wanted: ReadonlySet<string>,
  focus: HintFocus = {},
): boolean {
  return hint.resources.some((resource) => {
    if (!wanted.has(resource)) return false;
    if (resource === "telemetry") {
      return overlaps(hint.scopes?.telemetry?.spacecraft_ids, focus.spacecraftIds?.() ?? null);
    }
    if (resource === "commanding") {
      return overlaps(
        hint.scopes?.commanding?.command_group_ids,
        focus.commandGroupIds?.() ?? null,
      );
    }
    return true;
  });
}

function overlaps(named: readonly string[] | undefined, shown: readonly string[] | null): boolean {
  if (named === undefined || shown === null) return true;
  return shown.some((id) => named.includes(id));
}

/**
 * Calls `refetch` when the server invalidates any of `resources` for the mission, and after a
 * socket reconnect. Takes the MissionId (the slug can't be passed, §12C); null pauses. A hint
 * scoped to spacecraft or command groups the screen does not show (`focus`) is ignored. Bursts are
 * coalesced: the first invalidation refetches at once, the rest of a `throttleMs` window (default
 * 2 s) refetch once at its end. A reconnect refetches immediately.
 *
 * `together`: for the reads of a screen that a stream of pushes keeps affecting (a craft in
 * contact). The read joins the screen's live tick (`./tick.ts`): the hint only marks it, and every
 * marked read starts in the same tick, at most once per `throttleMs`, after the screen is ready, so
 * no read starts behind another (QA-12501). The first refetch is up to 250 ms after the hint, not at
 * once. `onTouch` runs on every hint that reaches the read, before any refetch (a patch from the push).
 */
export function useMissionInvalidation(
  missionId: Readonly<Ref<MissionId | null>>,
  resources: readonly MissionResource[],
  refetch: () => void,
  options: Readonly<{
    throttleMs?: number;
    focus?: HintFocus;
    together?: boolean;
    onTouch?: () => void;
    /** Whether a hint that reaches the read should refetch it (`onTouch` runs either way). */
    when?: () => boolean;
  }> = {},
) {
  const wanted = new Set<string>(resources);
  const topic = computed(() => (missionId.value ? `mission:${missionId.value}` : null));
  const gap = options.throttleMs ?? defaultThrottleMs;
  const run = options.together ? tickRun(gap, refetch) : coalesce(refetch, gap);
  useChannelEvent(topic, "invalidate", invalidateHint, {
    onEvent: (payload) => {
      if (!hintTouches(payload, wanted, options.focus)) return;
      options.onTouch?.();
      if (options.when?.() ?? true) run.call();
    },
    onResync: run.flush,
  });
}

/** The same two calls as `coalesce`, on the screen's tick. */
function tickRun(gap: number, refetch: () => void) {
  const member = joinTick(gap, refetch);
  if (getCurrentScope()) onScopeDispose(member.leave);
  return { call: member.mark, flush: member.runNow };
}
