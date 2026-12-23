import { openConsole } from "./support/console.ts";
import { DEMO, storageStateFor } from "./support/env.ts";
import { expect, test } from "./support/fixtures.ts";
import { waitForScreen } from "./support/screen.ts";

// QA-1602: a member opening a service identity link is told who sees it, without a read the server
// must refuse (no 403, so the screen is nominal, not degraded). Parallel-safe: reads only.
test.use({ storageState: storageStateFor("operator") });

test("a member sees who can see a service identity and the console asks nothing", async ({
  page,
}) => {
  const asked: string[] = [];
  page.on("request", (r) => {
    if (r.url().includes("/service-identities")) asked.push(r.url());
  });
  await openConsole(page, `/console/${DEMO.organizationSlug}/org/people/services/qa-service`);
  const ready = await waitForScreen(page, "org.people.service");
  expect(ready.state).toBe("nominal");
  await expect(page.getByText("Org admins see this.")).toBeVisible();
  await expect(page.getByRole("heading", { level: 1 })).toHaveCount(1);
  expect(asked).toEqual([]);
});
