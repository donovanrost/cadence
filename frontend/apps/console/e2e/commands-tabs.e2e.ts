import { jsonProblem, missionApi, missionPath, openConsole } from "./support/console.ts";
import { allow, expect, test } from "./support/fixtures.ts";
import { waitForScreen } from "./support/screen.ts";

// QA-2414: the Commands tabs, headline and "Nothing awaits your GO" come from the server's counts,
// never from the pages loaded. The mission here holds more groups than a page: the group awaiting
// the viewer's GO is not on the first page of the default tab, yet the headline and the tab count
// say it. The server's answers are staged (a real mission with more than a page of groups would cost
// more than a journey's budget to create); the server's own counts and tab pages are proved by
// `tabs_test.exs` and `command_group_reads_scaling_test.exs`. Parallel-safe: it stages nothing.
const row = (id: string, title: string, awaiting: boolean) => ({
  id,
  state: "approval_pending",
  title,
  requested_by: { actor_kind: "user", user_id: "someone-else" },
  requested_at: "2026-12-18T09:00:00Z",
  requested_approver_user_id: null,
  member_count: 1,
  target_count: 1,
  command_count: 1,
  second_go_required: true,
  awaiting_me: awaiting,
  operation_id: null,
});

const counts = { awaiting: 1, pending: 3, queued: 0, closed: 0 };

test.describe("Commands tabs are counted by the server", () => {
  test("a GO waiting beyond the first page is in the headline and the tab count", async ({
    page,
  }) => {
    await page.route(missionApi("command-groups?*"), async (route) => {
      const url = new URL(route.request().url());
      const tab = url.searchParams.get("tab");
      const body =
        tab === "awaiting"
          ? {
              data: { groups: [row("g-oldest", "Safe-mode exit, EARENDIL-004", true)] },
              meta: { next_cursor: null, counts },
            }
          : {
              // The first page of "Waiting for a GO": two newer requests, none of them mine.
              data: {
                groups: [row("g-new-1", "Heater trim", false), row("g-new-2", "Load shed", false)],
              },
              meta: { next_cursor: "page-2", counts },
            };
      return route.fulfill({
        status: 200,
        contentType: "application/json",
        body: JSON.stringify(body),
      });
    });

    await openConsole(page, missionPath("commands"));
    await waitForScreen(page, "ops.commands");

    await expect(page.getByRole("heading", { level: 1 })).toContainText("1 await your GO");
    const awaiting = page.getByRole("navigation", { name: "Request state" }).getByRole("link", {
      name: /Awaiting your GO/,
    });
    await expect(awaiting).toContainText("1");
    await expect(page.getByText("Nothing awaits your GO.")).toHaveCount(0);

    await awaiting.click();
    await expect(page.getByRole("link", { name: "Safe-mode exit, EARENDIL-004" })).toBeVisible();
  });

  test("an empty GO queue is said only when the server counted none", async ({ page }) => {
    await page.route(missionApi("command-groups?*"), async (route) => {
      const url = new URL(route.request().url());
      const counted = { awaiting: 0, pending: 1, queued: 0, closed: 0 };
      const body = {
        data: {
          groups:
            url.searchParams.get("tab") === "awaiting" ? [] : [row("g-1", "Load shed", false)],
        },
        meta: { next_cursor: null, counts: counted },
      };
      return route.fulfill({
        status: 200,
        contentType: "application/json",
        body: JSON.stringify(body),
      });
    });

    await openConsole(page, missionPath("commands?awaiting=me"));
    await waitForScreen(page, "ops.commands");
    await expect(page.getByText("Nothing awaits your GO.")).toBeVisible();
    await expect(page.getByRole("heading", { level: 1 })).toContainText("1 waiting for a GO");
  });

  test.describe("when the list can't be read", () => {
    test.use({ allowedDiagnostics: allow(/command-groups.* -> 500/, /status of 500/) });

    test("no tab claims to be empty and the headline claims nothing", async ({ page }) => {
      await page.route(missionApi("command-groups?*"), (route) =>
        route.fulfill(jsonProblem(500, "internal_error")),
      );
      await openConsole(page, missionPath("commands?awaiting=me"));
      await expect(page.getByRole("heading", { level: 1 })).toHaveText(/Commands/);
      await expect(page.getByText("Nothing awaits your GO.")).toHaveCount(0);
      await expect(page.getByText("No requests waiting")).toHaveCount(0);
    });
  });
});
