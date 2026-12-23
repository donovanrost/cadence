import type { Page } from "@playwright/test";

/** What the console publishes when a screen is ready (src/observability/screen/marks.ts). */
export type ScreenReady = Readonly<{
  route: string;
  state: "nominal" | "degraded" | "stale";
  /** Milliseconds from the navigation start (warm) or the page's origin (cold). Never asserted by a journey test. */
  ms: number;
  seq: number;
}>;

type Allowed = "degraded" | "stale";

/**
 * For a11y and keyboard passes: the page is checked as it is shown, so a screen that landed
 * `degraded` or `stale` still counts as ready. A journey that cares passes its own `allow`.
 */
export const ANY_STATE = { allow: ["degraded", "stale"] } as const;

/** Past the console's own 15 s never-ready report, so a stuck screen fails with the pending list named. */
const WAIT_MS = 20_000;

/** The sequence number of the current navigation epoch (0 before the first). Read it before the action that navigates. */
export async function readScreenSeq(page: Page): Promise<number> {
  return page.evaluate(() => Number(document.body.dataset["screenSeq"] ?? "0"));
}

/**
 * Waits until the console says the screen is ready (`body[data-screen-ready]`): route resolved,
 * shell ready, no read pending, first live frame applied, frame presented.
 *
 * - `route`: the route name the screen must be (`ops.fleet`); omit to accept any.
 * - `after`: only a navigation newer than this `readScreenSeq` counts (use it after clicking a link,
 *   since the previous screen's mark stays until the router resolves the next).
 * - `allow`: a screen that landed `degraded` (a read failed) or `stale` fails the wait unless listed.
 *   A screen that is never ready fails with the components still pending.
 */
export async function waitForScreen(
  page: Page,
  route?: string,
  options: Readonly<{ after?: number; allow?: readonly Allowed[] }> = {},
): Promise<ScreenReady> {
  const after = options.after ?? -1;
  // One read decides and returns what it saw: a redirecting screen (org home) starts the next
  // epoch right after its ready, which clears the attributes, so a second read would find nothing.
  const handle = await page.waitForFunction(
    ({ route: wanted, after: seq }) => {
      const body = document.body;
      if (Number(body.dataset["screenSeq"] ?? "0") <= seq) return null;
      const state = body.dataset["screenState"] ?? "";
      const ready = body.dataset["screenReady"];
      if (state !== "never" && (ready === undefined || (wanted !== undefined && ready !== wanted)))
        return null;
      return {
        route: ready ?? "",
        state,
        pending: body.dataset["screenPending"] ?? "",
        ms: Number(body.dataset["screenMs"] ?? "0"),
        seq: Number(body.dataset["screenSeq"] ?? "0"),
      };
    },
    { route, after },
    { timeout: WAIT_MS },
  );
  const found = await handle.jsonValue();
  if (found === null) throw new Error("waitForScreen: the wait returned no screen");
  if (found.state === "never")
    throw new Error(`screen not ready after 15 s; pending: ${found.pending}`);
  const state = found.state;
  if (state !== "nominal" && state !== "degraded" && state !== "stale")
    throw new Error(`screen ${found.route} has an unknown state ${state}`);
  if (state !== "nominal" && !options.allow?.includes(state))
    throw new Error(
      `screen ${found.route} is ${state}; pass allow: ["${state}"] if that is expected`,
    );
  return { route: found.route, state, ms: found.ms, seq: found.seq };
}
