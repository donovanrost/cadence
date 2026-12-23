import { jsonProblem, missionApi, missionPath, openConsole } from "./support/console.ts";
import { DEMO } from "./support/env.ts";
import { allow, expect, test } from "./support/fixtures.ts";
import { WORDS } from "./support/outcomes.ts";
import { waitForScreen } from "./support/screen.ts";

// QA-2509: a refresh that fails after a good read keeps the old body and says so (the stale mark,
// `data-screen-state=stale`); Retry brings the fresh read back. Parallel-safe: it stages nothing, and
// the failure is a routed 500 on the screen's own read after a real first read.
const readiness = missionApi("readiness");
const topic = `mission:${DEMO.missionId}`;

test.describe("a failed refresh", () => {
  test.use({ allowedDiagnostics: allow(/\/readiness -> 500/, /status of 500/) });

  test("keeps the old body, shows the stale word, and Retry clears it", async ({ page }) => {
    let failing = false;
    await page.route(readiness, async (route) => {
      if (failing) return route.fulfill(jsonProblem(500, "internal_error"));
      return route.continue();
    });
    // The server's own `invalidate` hint is what refetches Readiness; the test raises one itself.
    let raise: (resources: string[]) => void = () => undefined;
    await page.routeWebSocket(
      (url) => url.pathname.endsWith("/websocket"),
      (ws) => {
        const server = ws.connectToServer();
        ws.onMessage((m) => server.send(m));
        server.onMessage((m) => ws.send(m));
        raise = (resources) =>
          ws.send(JSON.stringify([null, null, topic, "invalidate", { resources }]));
      },
    );

    await openConsole(page, missionPath("setup"));
    await waitForScreen(page, "setup.readiness");
    const heading = page.getByRole("heading", { level: 1 });
    const before = await heading.textContent();
    await expect(page.locator("body")).toHaveAttribute("data-screen-state", "nominal");

    failing = true;
    raise(["spacecraft"]);
    const callout = page.getByRole("status").filter({ hasText: WORDS.refreshFailed });
    await expect(callout).toBeVisible();
    await expect(callout).toContainText("Showing data read at");
    await expect(heading).toHaveText(before ?? "");
    await expect(page.locator("body")).toHaveAttribute("data-screen-state", "stale");

    failing = false;
    await callout.getByRole("button", { name: "Retry" }).click();
    await expect(callout).toHaveCount(0);
    await expect(page.locator("body")).toHaveAttribute("data-screen-state", "nominal");
  });
});
