import { TransportItemType, type TransportItem } from "@grafana/faro-web-sdk";

/**
 * What leaves the browser (F1 design section 7 and 8). A pure function over a transport item:
 * it drops what it cannot classify, removes the user and rewrites the page URL to the route
 * pattern, scrubs every string, and moves production frame URLs to the one virtual origin the
 * receiver's source-map block is keyed on. Opaque ids and the trace and span ids are not touched
 * inside trace items (a slow span must correlate with the server's own log lines).
 */

/** The receiver's `minified_path_prefix` (dev/alloy/config.alloy) is this origin plus `/console/`. */
export const VIRTUAL_ORIGIN = "https://console.cadence.invalid";

const ASSET_FRAME = /^https?:\/\/[^/]+\/console\/assets\//;
const MAX_TEXT = 300;
const UUID = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi;
const EMAIL = /[^\s@/]+@[^\s@/]+\.[^\s@/]+/g;
const HEX_RUN = /\b[0-9a-f]{8,}\b/gi;
const PATH_QUERY = /(\/[^\s?#"']*)[?#][^\s"']*/g;
/** Keys whose values are identifiers or times the backend needs as they are. */
const KEEP_KEYS: ReadonlySet<string> = new Set([
  "traceId",
  "spanId",
  "parentSpanId",
  "trace_id",
  "span_id",
  "timestamp",
  "fingerprint",
  "bundleid",
]);

const KNOWN_TYPES: ReadonlySet<string> = new Set<string>([
  TransportItemType.EXCEPTION,
  TransportItemType.LOG,
  TransportItemType.MEASUREMENT,
  TransportItemType.TRACE,
  TransportItemType.EVENT,
]);

export type ScrubEnvironment = Readonly<{
  /** Current org and mission slugs (route params), by role; replaced by a word. */
  slugs: () => Readonly<{ org?: string; mission?: string }>;
  /** The current route's pattern (`/:org/:mission/fleet`), never the real path. */
  pagePattern: () => string;
}>;

function escapePattern(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function replaceSlug(text: string, slug: string | undefined, word: string): string {
  if (slug === undefined || slug.length < 3) return text;
  return text.replace(new RegExp(`(?<![\\w-])${escapePattern(slug)}(?![\\w-])`, "g"), word);
}

function scrubText(text: string, env: ScrubEnvironment, keepIds: boolean): string {
  const { org, mission } = env.slugs();
  let out = text.replace(PATH_QUERY, "$1");
  if (!keepIds) out = out.replace(EMAIL, "<email>").replace(UUID, "<id>").replace(HEX_RUN, "<id>");
  out = replaceSlug(replaceSlug(out, org, "<org>"), mission, "<mission>");
  return keepIds || out.length <= MAX_TEXT ? out : `${out.slice(0, MAX_TEXT)}…`;
}

function rewriteFrame(filename: string): string {
  return filename.replace(ASSET_FRAME, `${VIRTUAL_ORIGIN}/console/assets/`).replace(/[?#].*$/, "");
}

function walk(value: unknown, key: string, env: ScrubEnvironment, keepIds: boolean): unknown {
  if (typeof value === "string") {
    if (KEEP_KEYS.has(key)) return value;
    if (key === "filename") return rewriteFrame(value);
    return scrubText(value, env, keepIds);
  }
  if (Array.isArray(value)) return value.map((entry: unknown) => walk(entry, key, env, keepIds));
  if (value !== null && typeof value === "object") {
    return Object.fromEntries(
      Object.entries(value).map(([name, entry]) => [name, walk(entry, name, env, keepIds)]),
    );
  }
  return value;
}

export function createBeforeSend(env: ScrubEnvironment) {
  return (item: TransportItem): TransportItem | null => {
    if (!KNOWN_TYPES.has(item.type)) return null;
    if (item.payload === null || typeof item.payload !== "object") return null;
    const keepIds = item.type === TransportItemType.TRACE;
    // The walk returns the payload's own shape with every string replaced by a string.
    // oxlint-disable-next-line typescript/no-unsafe-type-assertion -- shape-preserving copy
    const payload = walk(item.payload, "", env, keepIds) as TransportItem["payload"];
    const { user: _user, ...meta } = item.meta;
    return {
      ...item,
      payload,
      meta: { ...meta, page: { ...meta.page, url: `${VIRTUAL_ORIGIN}${env.pagePattern()}` } },
    };
  };
}
