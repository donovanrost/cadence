import { fileURLToPath } from "node:url";
import { storageStateFor } from "../support/env.ts";
import { SESSION_OF, type CrawlPersona } from "./personas.ts";

const at = (rel: string) => fileURLToPath(new URL(rel, import.meta.url));

/** The route table the unit test dumped (run.sh step 1). */
export const ROUTES_FILE = at("../.crawl/routes.json");
/** The generated inventory (prepare writes it, the crawl project reads it when its spec loads). */
export const INVENTORY_FILE = at("../.crawl/inventory.json");
/** Where each visit leaves its record; merge.ts reads them all. */
export const VISITS_DIR = at("../../test-results/crawl/visits");
/** `dev/stack up --measure` writes what the stack is (spacecraft count, profile, history) here. */
export const STACK_MARKER = at("../../../../../var/stack/measure.json");
/** What run.sh's preflight saw (production build, load, quiet); merge.ts puts it in the report. */
export const PREFLIGHT_FILE = at("../.crawl/preflight.json");
/** `CRAWL_IN_CONTACT=1`: the craft whose telemetry pass run.sh booked, and when the pass ends (QA-12501). */
export const IN_CONTACT_FILE = at("../.crawl/in-contact.json");
/** The env administrator's session after the admin-mode step-up (prepare writes it). */
export const ADMIN_MODE_STATE = at("../.auth/admin-mode.json");

/** The saved browser session a crawl persona visits with; `null` is anonymous (an empty context). */
export function sessionFileFor(persona: CrawlPersona): string | null {
  const key = SESSION_OF[persona];
  if (key === null) return null;
  return persona === "admin" ? ADMIN_MODE_STATE : storageStateFor(key);
}
