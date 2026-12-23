// The craft in contact (QA-12501): `CRAWL_IN_CONTACT=1` makes run.sh book a telemetry pass that is
// still streaming (dev/seed/earendil_streaming_pass.exs) and write it here. prepare reads the craft;
// run.sh asks `check` after the visits, because a crawl that outlived the pass read a craft at rest.
// Node type stripping: erasable TS only.
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

export type InContact = Readonly<{ spacecraft_id: string; starts_at: string; ends_at: string }>;

export function readInContact(file: string): InContact {
  if (!existsSync(file))
    throw new Error(
      `CRAWL_IN_CONTACT=1 but ${file} does not exist: run the crawl with run.sh, which books the pass (dev/seed/earendil_streaming_pass.exs)`,
    );
  const body = JSON.parse(readFileSync(file, "utf8")) as Record<string, unknown>;
  const { spacecraft_id, starts_at, ends_at } = body;
  if (
    typeof spacecraft_id !== "string" ||
    typeof starts_at !== "string" ||
    typeof ends_at !== "string"
  )
    throw new Error(`${file} does not name a spacecraft and a pass`);
  return { spacecraft_id, starts_at, ends_at };
}

/** True while the booked pass is still running at `now` (epoch ms): the crawl read a craft in contact. */
export const streamingAt = (pass: InContact, now: number) =>
  Date.parse(pass.starts_at) <= now && now < Date.parse(pass.ends_at);

// `node e2e/crawl/in-contact.ts check <file>`: exit 1 when the pass has ended.
if (process.argv[1] === fileURLToPath(import.meta.url) && process.argv[2] === "check") {
  const pass = readInContact(process.argv[3] ?? "");
  const ends = Date.parse(pass.ends_at);
  if (Date.now() >= ends) {
    console.error(
      `[crawl] the pass of ${pass.spacecraft_id} ended ${pass.ends_at}, before the visits did: this crawl did not read a craft in contact`,
    );
    process.exit(1);
  }
  console.log(
    `[crawl] craft in contact all through the visits: ${pass.spacecraft_id}, pass ends ${pass.ends_at} (${Math.round((ends - Date.now()) / 1000)} s left)`,
  );
}
