import type { Page } from "@playwright/test";
import { expect, test } from "./support/fixtures.ts";
import { renderingSweep } from "./support/rendering-sweep.ts";

// A data: URL, because the sweep skips about:blank.
const show = (page: Page, html: string) =>
  page.goto(`data:text/html;charset=utf-8,${encodeURIComponent(html)}`);

// The sweep itself, on a page the test builds (no server data): it must read visible text and the
// attributes people read, and leave hidden and legitimate content alone. Parallel-safe, stages nothing.
test.describe("renderingSweep on a page", () => {
  test("finds leaked values in visible text and in readable attributes", async ({ page }) => {
    await show(
      page,
      `<!doctype html><title>Pass NaN</title><main>
      <p>Last AOS 1970-01-01 00:00:00Z</p>
      <button aria-label="Open [object Object]">Open</button>
      <span title="undefined"></span>
      <input placeholder="Search null" />
      <p style="text-transform: uppercase">source null</p>
    </main>`,
    );
    const hits = await renderingSweep(page);
    expect(hits.map((hit) => `${hit.pattern}:${hit.surface}`).toSorted()).toEqual([
      "epoch:text",
      "nan:document-title",
      "null:placeholder",
      "null:text",
      "object-object:aria-label",
      "undefined:title",
    ]);
    await show(page, "<main>Clean</main>");
  });

  test("leaves hidden content and ordinary words alone", async ({ page }) => {
    await show(
      page,
      `<!doctype html><title>Passes</title><main>
      <p hidden>undefined</p><p style="display:none">NaN</p><template>null</template>
      <p>Nanette, Nullarbor and a nullable field. Infinite loop. T+00:12:03 and T+12d.</p>
    </main>`,
    );
    expect(await renderingSweep(page)).toEqual([]);
  });
});
