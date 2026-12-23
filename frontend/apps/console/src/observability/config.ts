import { decode, nullable, number, object, string, type Decoded } from "@/api/decode.ts";

/**
 * How the console learns that Faro is wanted. The server writes `<meta name="cadence-faro">` only
 * when `CADENCE_FARO_URL` is set (never in production), so without the tag the Faro chunk is never
 * requested. The page-global override can only turn Faro OFF (the e2e suite does that); it can never
 * load Faro on a page the server did not configure (DEC-F1-1).
 */
const faroConfig = object({
  url: string,
  app: string,
  environment: string,
  stack: nullable(string),
  sampleRate: number,
});

export type FaroConfig = Decoded<typeof faroConfig>;

export const FARO_OFF = "off";

function isCollectorUrl(text: string): boolean {
  try {
    const url = new URL(text);
    return (url.protocol === "http:" || url.protocol === "https:") && url.host !== "";
  } catch {
    return false;
  }
}

/** `override` is `window.__CADENCE_FARO__`. Returns null on anything missing, off or malformed. */
export function readFaroConfig(
  doc: Pick<Document, "querySelector">,
  override: unknown,
): FaroConfig | null {
  if (override === FARO_OFF) return null;
  const content = doc.querySelector('meta[name="cadence-faro"]')?.getAttribute("content");
  if (!content) return null;
  let parsed: unknown;
  try {
    parsed = JSON.parse(content);
  } catch {
    return null;
  }
  const result = decode(faroConfig, parsed);
  if (!result.ok) return null;
  const config = result.value;
  if (!isCollectorUrl(config.url) || config.sampleRate < 0 || config.sampleRate > 1) return null;
  return config;
}
