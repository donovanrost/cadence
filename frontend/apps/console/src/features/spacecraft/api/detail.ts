import {
  type Reader,
  decoders,
  spacecraftId as spacecraftIdReader,
  scid as scidReader,
  type Decoded,
  type MissionId,
  type SpacecraftId,
  type ApiResult,
  request,
} from "@/api/index.ts";
import { telemetryFreshness } from "./spacecraft.ts";

const { array, boolean, integer, nullable, object, oneOf, string, timestamp, token } = decoders;

export const checkStatuses = ["ready", "blocker", "caution", "not_set_up"] as const;

export const directions = ["inbound", "outbound", "bidirectional"] as const;

const nullOnly: Reader<null> = (value, path = "") => {
  // v1: configuration arrives with change sets (DECISIONS #1); a value here needs a new decoder.
  if (value !== null) throw new decoders.DecodeError(path, "null (configuration not in v1)");
  return null;
};

const rule = object({
  id: token,
  name: string,
  purpose: nullable(string),
  direction: oneOf(directions),
  role: oneOf(["primary", "candidate", "contributing"]),
  enabled: boolean,
  active: boolean,
  // No version: a route names the transport and the current version resolves at apply (DECISIONS #104).
  transport: object({ id: token, name: string }),
  /**
   * U79 (api, additive; optional until it lands): where the route comes from, the extra route it
   * belongs to (Edit / Remove key on it; two legs share one), and its station.
   */
  origin: decoders.optional(decoders.knownText(["profile", "spacecraft"] as const)),
  route_id: decoders.optional(nullable(token)),
  station: decoders.optional(
    nullable(
      object({
        id: token,
        // free-text: the station's short code, an identifier (null when the station is gone).
        code: nullable(string),
        name: nullable(string),
      }),
    ),
  ),
});

/** Readiness checks (Reads.SpacecraftDetail); a new one reads as its key. */
export const readinessKeys = ["identity", "profile", "routing", "telemetry"] as const;

export const check = object({
  key: decoders.knownText(readinessKeys),
  status: oneOf(checkStatuses),
  title: string,
  body: string,
});

/** `ready` is the server's (no blocker in identity, profile, routing); a disagreement isn't a failed read (qa 11-13). */
export const detailReader = object({
  spacecraft: object({
    id: spacecraftIdReader,
    name: string,
    scid: nullable(scidReader),
    norad_id: nullable(integer),
    plane: nullable(integer),
    slot: nullable(integer),
    last_received_at: nullable(timestamp),
  }),
  profile: nullable(
    object({
      id: token,
      name: nullable(string),
      version: integer,
      latest_version: nullable(integer),
    }),
  ),
  /**
   * #1201 (ground #1204): the managed source endpoint its routes deliver to. `id` is the
   * source_endpoint kind's entity; `exists` is false until a route or the telemetry app creates it.
   */
  managed_source_endpoint: object({
    id: token,
    exists: boolean,
    // free-text: the provider's own name for the spacecraft; null when none is set.
    source_ref: nullable(string),
  }),
  configuration: nullOnly,
  /** L22 (api 8243895f1): the running switches from the active configuration; null = unknown. */
  commanding_enabled: decoders.optional(nullable(boolean)),
  telemetry_enabled: decoders.optional(nullable(boolean)),
  telemetry: telemetryFreshness,
  // grows with the profile's and the craft's own routes (no server bound): thins past 1,000, the count kept (QA-2416)
  routing_rules: decoders.cut(rule, 1000, "Routing rules"),
  readiness: object({ ready: boolean, checks: array(check, 20) }),
});

export type SpacecraftDetail = Decoded<typeof detailReader>;

export function fetchSpacecraftDetail(
  key: Readonly<{ missionId: MissionId; spacecraftId: SpacecraftId }>,
  signal: AbortSignal,
): Promise<ApiResult<SpacecraftDetail>> {
  return request(
    `/missions/${encodeURIComponent(key.missionId)}/spacecraft/${encodeURIComponent(key.spacecraftId)}`,
    detailReader,
    { signal },
  );
}
