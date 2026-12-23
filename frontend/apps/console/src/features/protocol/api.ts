import {
  decoders as d,
  request,
  requestPage,
  scid as scidReader,
  spacecraftId as spacecraftIdReader,
  type ApiResult,
  type Decoded,
  type MissionId,
  type Page,
  type SpacecraftLocator,
} from "@/api/index.ts";

/**
 * #1211: what the protocol layer refused or couldn't make sense of (contract: docs/apogee/api/ops.md
 * "Protocol anomalies"). Three mission reads, none per spacecraft: a page, a summary by finding, and
 * the relay refusals open now. The wire carries keys; words.ts words them.
 */

/** The closed kind vocabulary (`ProtocolAnomaly.kinds/0`). */
export const anomalyKinds = [
  "frame_decode_dropped",
  "frame_reassembly_error",
  "frame_sequence_discontinuity",
  "master_channel_frame_count_discontinuity",
  "partial_packet_on_frame_count_discontinuity",
  "orphan_packet_continuation",
  "first_header_pointer_resynchronization",
  "continuation_decode_failed",
  "invalid_space_packet",
  "oid_validation_failed",
  "scid_mismatch",
  "relay_origin_archived",
  "relay_origin_unroutable",
  "relay_origin_unavailable",
] as const;
export type AnomalyKind = (typeof anomalyKinds)[number];

/** A craft as the server resolves it: name and SCID are null when unresolved (never shown as ids). */
const craft = d.object({
  id: spacecraftIdReader,
  // free-text: the spacecraft's display name
  name: d.nullable(d.string),
  scid: d.nullable(scidReader),
});
/** An endpoint as the server labels it: null when unresolved. */
const endpoint = d.object({
  id: d.token,
  // free-text: the endpoint's label
  label: d.nullable(d.string),
});
export type AnomalyCraft = Decoded<typeof craft>;
export type AnomalyEndpoint = Decoded<typeof endpoint>;

/**
 * `cause`: the key that makes identical findings identical, or null for a kind with none. The
 * documented keys are relay_origin_unavailable's; it's an open set, so another reads unrecognized.
 */
export const anomalyCauses = [
  "circuit_open",
  "partition_not_running",
  "partition_outcome_unknown",
  "relay_handoff_expired",
  "unknown",
] as const;
export type AnomalyCause = (typeof anomalyCauses)[number];
const cause = d.nullable(d.knownText(anomalyCauses));

const anomaly = d.object({
  id: d.token,
  kind: d.knownText(anomalyKinds),
  cause,
  recorded_at: d.timestamp,
  evidence_id: d.nullable(d.token),
  spacecraft: d.nullable(craft),
  /** Where the evidence arrived: a relay's endpoint for the relay kinds (#1189). */
  source_endpoint: d.nullable(endpoint),
  scid: d.nullable(d.integer),
  vcid: d.nullable(d.integer),
  map_id: d.nullable(d.integer),
  frame_seq: d.nullable(d.integer),
  /** An allowlist per kind (ops.md); a key another kind doesn't carry is absent. */
  detail: d.object({
    origin_spacecraft_id: d.optional(d.nullable(d.token)),
    origin_endpoint_id: d.optional(d.nullable(d.token)),
    packets: d.optional(d.nullable(d.integer)),
    attempts: d.optional(d.nullable(d.integer)),
    waited_ms: d.optional(d.nullable(d.integer)),
    window_ms: d.optional(d.nullable(d.integer)),
    // The hand-off's failed reply, the same keys as cause (ops.md).
    reason: d.optional(cause),
    cause: d.optional(cause),
    expected_scid: d.optional(d.nullable(d.integer)),
    observed_scid: d.optional(d.nullable(d.integer)),
  }),
});
export type Anomaly = Decoded<typeof anomaly>;

/** A page of the list holds at most this many (ops.md: limit 1–200). */
export const ANOMALY_PAGE_LIMIT = 100;
// bound: a page of at most 200 (limit 1-200, apps/cadence_web/lib/cadence_web/console/telemetry/protocol_anomaly_controller.ex:101)
const anomaliesPage = d.object({ anomalies: d.array(anomaly, 200) });

export type AnomalyKey = Readonly<{
  missionId: MissionId;
  kinds: readonly AnomalyKind[];
  spacecraftId: SpacecraftLocator | null;
  sourceEndpointId: string | null;
  /** ISO-8601; the server's default is the last 24 h, at most 31 days. */
  from: string | null;
  to: string | null;
  /** A page's size (1–200); ANOMALY_PAGE_LIMIT when absent. */
  limit?: number;
}>;

const base = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/protocol-anomalies`;

export function anomaliesPath(key: AnomalyKey, cursor: string | null): string {
  const params = new URLSearchParams({ limit: String(key.limit ?? ANOMALY_PAGE_LIMIT) });
  if (key.kinds.length) params.set("kind", key.kinds.join(","));
  if (key.spacecraftId) params.set("spacecraft_id", key.spacecraftId);
  if (key.sourceEndpointId) params.set("source_endpoint_id", key.sourceEndpointId);
  if (key.from) params.set("from", key.from);
  if (key.to) params.set("to", key.to);
  if (cursor !== null) params.set("cursor", cursor);
  return `${base(key.missionId)}?${params.toString()}`;
}

/** One page of anomalies, newest first, after `cursor`. There's no total (ops.md). */
export async function fetchAnomalies(
  key: AnomalyKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<Anomaly, null>>> {
  const r = await requestPage(anomaliesPath(key, cursor), anomaliesPage, { signal });
  return r.ok
    ? { ok: true, value: { items: r.value.value.anomalies, next: r.value.nextCursor, meta: null } }
    : r;
}

const group = d.object({
  kind: d.knownText(anomalyKinds),
  cause,
  anomalies: d.integer,
  spacecraft_count: d.integer,
  // bound: at most 20 named per group ([1:20], apps/cadence_mission_runtime/lib/cadence/mission_runtime/protocol_anomalies.ex:144,150)
  spacecraft: d.array(craft, 20),
  source_endpoints: d.array(endpoint, 20),
  first_seen: d.timestamp,
  last_seen: d.timestamp,
});
export type Finding = Decoded<typeof group>;
const summaryReader = d.object({
  from: d.timestamp,
  to: d.timestamp,
  // One group per (kind, cause) and the causes are an open set: read the first 500 and count the rest.
  groups: d.cut(group, 500, "Protocol findings"),
});
export type AnomalySummary = Decoded<typeof summaryReader>;

/** One finding per (kind, cause), newest first; the headline is spacecraft_count and the span. */
export function fetchAnomalySummary(
  key: Readonly<{ missionId: MissionId; from: string | null; to: string | null }>,
  signal?: AbortSignal,
): Promise<ApiResult<AnomalySummary>> {
  const params = new URLSearchParams();
  if (key.from) params.set("from", key.from);
  if (key.to) params.set("to", key.to);
  const q = params.toString();
  return request(
    `${base(key.missionId)}/summary${q ? `?${q}` : ""}`,
    summaryReader,
    signal ? { signal } : {},
  );
}

const refusal = d.object({
  spacecraft: craft,
  relay: endpoint,
  since: d.timestamp,
  last_refused_at: d.timestamp,
  refusals: d.integer,
  cause,
});
export type OpenRefusal = Decoded<typeof refusal>;
const openRefusalsReader = d.object({
  observed_at: d.timestamp,
  window_s: d.integer,
  /** `degraded`: the durable history couldn't be read, so the list may be stale (ops.md). */
  receipts: d.knownText(["ok", "degraded"] as const),
  truncated: d.boolean,
  // bound: the server shows at most 200 and says `truncated` past them (apps/cadence_telemetry/lib/cadence/telemetry/relay_refusal_attention/open_refusals.ex:23)
  refusals: d.array(refusal, 200),
});
export type OpenRefusals = Decoded<typeof openRefusalsReader>;

/** The (origin craft, relay) pairs refused now; polled, no invalidate topic yet (ops.md). */
export function fetchOpenRefusals(
  missionId: MissionId,
  signal?: AbortSignal,
): Promise<ApiResult<OpenRefusals>> {
  return request(`${base(missionId)}/open-refusals`, openRefusalsReader, signal ? { signal } : {});
}
