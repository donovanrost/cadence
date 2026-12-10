import type { MissionId } from "@/api/index.ts";
import { isKnown, decoders as d, requestPage, type ApiResult, type Decoded } from "@/api/index.ts";

/**
 * M24 encode preview for Approve A3 (commanding.md §encoding): the command payload bytes release
 * would send, from the request's own model revision. Payload only, before transport framing. A
 * request whose revision isn't active fails closed (that command's entry says why it's
 * unavailable); the console never falls back to the current catalog.
 */

export type EncodingView =
  | Readonly<{
      ok: true;
      encoding: Readonly<{ command_request_id: string; size_bytes: number; hex: string }>;
    }>
  | Readonly<{ ok: false; reason: string }>;

/** commanding.md encode_unavailable: why a request's bytes can't be shown. */
const encodeReasons = [
  "revision_superseded",
  "revision_not_active",
  "basis_unavailable",
  "encode_failed",
] as const;
const REASONS: Readonly<Record<(typeof encodeReasons)[number], string>> = {
  revision_superseded: "the catalog revision it was submitted against has been superseded",
  revision_not_active: "its catalog revision isn't active",
  basis_unavailable: "its encoding basis isn't available",
  encode_failed: "encoding failed",
};

/**
 * One stacked command's preview. `outcome` says which of the fields are set: the bytes for
 * "encoded", `reason` (and `detail`) for "unavailable"; a newer outcome reads as unavailable.
 */
const encodingEntry = d.object({
  position: d.integer,
  command_request_id: d.token,
  outcome: d.known(["encoded", "unavailable"] as const),
  size_bytes: d.nullable(d.integer),
  hex: d.nullable(d.string),
  /** A reason REASONS words; a newer one reads as words. */
  reason: d.nullable(d.knownText(encodeReasons)),
  detail: d.nullable(d.string),
});
const encodingsReader = d.object({ encodings: d.array(encodingEntry, 1_000) });
type EncodingEntry = Decoded<typeof encodingEntry>;

function viewOf(e: EncodingEntry): EncodingView {
  if (isKnown(e.outcome) && e.outcome === "encoded" && e.hex !== null && e.size_bytes !== null)
    return {
      ok: true,
      encoding: { command_request_id: e.command_request_id, size_bytes: e.size_bytes, hex: e.hex },
    };
  if (e.reason === null) return { ok: false, reason: "its encoding isn't available" };
  const words = isKnown(e.reason) ? REASONS[e.reason] : e.reason.unrecognized.replaceAll("_", " ");
  // Only an encoder failure's detail is words; the others carry a revision id.
  const detail = e.reason === "encode_failed" ? e.detail : null;
  return { ok: false, reason: `${words}${detail ? ` (${detail})` : ""}` };
}

/**
 * Each stacked command's bytes as the group's first target's request encodes them, by position:
 * one request however many commands the stack has (commanding.md `GET .../encodings`).
 */
export async function fetchGroupEncodings(
  missionId: MissionId,
  groupId: string,
  signal?: AbortSignal,
): Promise<ApiResult<Map<number, EncodingView>>> {
  const r = await requestPage(
    `/missions/${encodeURIComponent(missionId)}/command-groups/${encodeURIComponent(groupId)}/encodings`,
    encodingsReader,
    signal ? { signal } : {},
  );
  if (!r.ok) return r;
  return { ok: true, value: new Map(r.value.value.encodings.map((e) => [e.position, viewOf(e)])) };
}

/** "0A 00 07": bytes in pairs, at most `max` shown. */
export function hexBytes(hex: string, max = 32): string {
  const pairs = hex.toUpperCase().match(/.{1,2}/g) ?? [];
  const shown = pairs.slice(0, max).join(" ");
  return pairs.length > max ? `${shown} …` : shown;
}
