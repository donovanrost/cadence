import type { MissionId, Page } from "@/api/index.ts";
import {
  decoders,
  request,
  stationId,
  type ApiResult,
  type Decoded,
  requestPage,
  spacecraftRef,
  decoders as d,
} from "@/api";
import { ephemerisReader } from "./ephemeris.ts";
import { type EphemerisCause, failedReasons, notReadyReasons } from "./ephemerisReasons.ts";

/** Requested shape: docs/apogee/plans/setup-shapes.md §G1 (final contract in api/setup.md). */
const { array, integer, known, nullable, object, oneOf, string, token } = decoders;

const station = object({
  id: stationId,
  display_name: string,
  // free-text: the station's short code, an identifier.
  code: nullable(string),
  /** U25: a name stem the operator confirms; present only when `code` is null, never stored. */
  suggested_code: decoders.optional(nullable(string)),
  provider: nullable(string),
  region: nullable(string),
  lifecycle_state: oneOf(["active", "archived"]),
  // null: the model has no station↔transport link yet (api); the columns are hidden then.
  transport_count: nullable(integer),
  routing_rule_count: nullable(integer),
  health: nullable(
    object({ status: oneOf(["nominal", "degraded", "down"]), since: nullable(string) }),
  ),
});
// grows with the mission's stations (no server bound): thins past 5,000, the count kept (QA-2416)
export const stationsReader = object({ stations: decoders.cut(station, 5000, "Ground stations") });
export type Station = Decoded<typeof station>;

/** Active stations; with `includeArchived`, archived ones too, after them (ux U82, api). */
export async function fetchStations(
  missionId: MissionId,
  signal: AbortSignal,
  includeArchived = false,
): Promise<ApiResult<readonly Station[]>> {
  const result = await request(
    `/missions/${encodeURIComponent(missionId)}/ground-stations${includeArchived ? "?include_archived=true" : ""}`,
    stationsReader,
    { signal },
  );
  return result.ok ? { ok: true, value: result.value.stations } : result;
}

/** A provider check's result (L12): the row's last validate / sync. */
const check = object({
  status: nullable(known(["healthy", "failed"] as const)),
  checked_at: nullable(decoders.timestamp),
  // free-text: the provider's own error message, shown as is.
  error: nullable(string),
});

const provider = object({
  id: token,
  name: string,
  // free-text: an open vocabulary (provider adapter keys).
  provider_type: token,
  /** null exactly when grant is null: an older direct binding (api-ops drift sweep). */
  account: nullable(object({ id: token, name: nullable(string) })),
  status: object({
    lifecycle_state: known(["active", "archived"] as const),
    last_validated_at: nullable(decoders.timestamp),
    last_synced_at: nullable(decoders.timestamp),
  }),
  station_count: integer,
  // L12 (api-ops 4f81a1d0d, setup.md "Mission providers").
  version: integer,
  policy_mode: known(["approval_required", "bounded_automatic"] as const),
  /** null: bound before account grants (an old direct binding). */
  grant: nullable(
    object({ id: token, version: integer, state: known(["active", "revoked"] as const) }),
  ),
  health: object({ validate: check, sync: check }),
  /** #968, #975: how it gets orbits and its spacecraft counted by orbit state. */
  ephemeris: ephemerisReader,
});
export type MissionProvider = Decoded<typeof provider>;
export const providerReader = provider;

export type MissionProviders = Readonly<{
  providers: readonly MissionProvider[];
  canManage: boolean;
}>;

export const providersReader = object({
  providers: decoders.cut(provider, 500, "Mission providers"),
  permissions: array(known(["providers.manage"] as const), 10),
});

/** `GET /missions/:id/providers`: `{providers, permissions}`; `providers.manage` gates the writes. */
export async function fetchProviders(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<MissionProviders>> {
  const result = await request(
    `/missions/${encodeURIComponent(missionId)}/providers`,
    providersReader,
    { signal },
  );
  return result.ok
    ? {
        ok: true,
        value: {
          providers: result.value.providers,
          canManage: result.value.permissions.includes("providers.manage"),
        },
      }
    : result;
}

/**
 * `GET /missions/:m/providers/:p/ephemeris/spacecraft?cause=&reason=` (#972; setup.md): the
 * spacecraft of one provider_ephemeris group, paged by spacecraft id. Now's row deep-links here.
 */
export type MembersKey = Readonly<{
  missionId: MissionId;
  providerId: string;
  cause: EphemerisCause;
  /** One closed code, or null for every member of the cause (each row then has its own). */
  reason: string | null;
}>;

const memberReader = d.object({
  /** name and scid are null for a spacecraft Cadence no longer knows. */
  spacecraft: spacecraftRef,
  reason: d.nullable(d.knownText([...failedReasons, ...notReadyReasons] as const)),
  // free-text: the server's fixed sentence for the code, never a provider's own words.
  detail: d.nullable(d.string),
  attempts: d.integer,
  next_retry_at: d.nullable(d.timestamp),
  since: d.timestamp,
});

export type EphemerisMember = Decoded<typeof memberReader>;

export async function fetchMembersPage(
  key: MembersKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<EphemerisMember, undefined>>> {
  const params = new URLSearchParams({ cause: key.cause, limit: "50" });
  if (key.reason !== null) params.set("reason", key.reason);
  if (cursor !== null) params.set("cursor", cursor);
  const path = `/missions/${encodeURIComponent(key.missionId)}/providers/${encodeURIComponent(key.providerId)}/ephemeris/spacecraft?${params.toString()}`;
  // bound: the ephemeris spacecraft page, `limit` 1 to 200 (apps/cadence_web/lib/cadence_web/console/ground_network/provider_ephemeris_controller.ex:61)
  const r = await requestPage(path, d.array(memberReader, 200), { signal });
  if (!r.ok) return r;
  return { ok: true, value: { items: r.value.value, next: r.value.nextCursor, meta: undefined } };
}

/**
 * L12 mission providers (api-ops 4f81a1d0d, setup.md): add by binding an org
 * account grant, validate, sync stations, archive. Validate and sync answer a result, not an error.
 */
const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/providers`;

export const policyModes = ["approval_required", "bounded_automatic"] as const;

const option = d.object({ key: d.token, label: d.string });

// The grant's allowed stations and services are not read: this sheet never draws them (the server
// checks them when the grant is bound), so there is no list here to cut (QA-2416, R133).
export const optionsReader = d.object({
  grants: d.cut(
    d.object({
      id: d.token,
      version: d.integer,
      account: d.object({ id: d.token, name: d.string, provider: option }),
    }),
    200,
    "Provider grants",
  ),
  policy_modes: d.array(d.object({ key: d.known(policyModes), label: d.string }), 10),
  deadline_behaviors: d.array(option, 10),
});

export function fetchProviderOptions(missionId: MissionId, signal: AbortSignal) {
  return request(`${base(missionId)}/options`, optionsReader, { signal });
}

export type BoundedBody = Readonly<{
  approved_station_substitutions: readonly string[];
  minimum_retained_duration_seconds: number;
}>;

export type AddProviderBody = Readonly<{
  grant_id: string;
  display_name: string;
  policy_mode: (typeof policyModes)[number];
  deadline_behavior?: string;
  bounded?: BoundedBody;
  /** The grant's version as offered; a stale one is 409 grant_changed. */
  expected_grant_version?: number;
}>;

const one = d.object({ provider: providerReader });

export async function addProvider(missionId: MissionId, body: AddProviderBody) {
  const r = await request(base(missionId), one, { method: "POST", body });
  return r.ok ? { ok: true as const, value: r.value.provider } : r;
}

const result = d.object({
  ok: d.boolean,
  stations: d.optional(d.nullable(d.integer)),
  // free-text: the provider's own message, shown as is.
  message: d.nullable(d.string),
});

export const checked = d.object({ provider: providerReader, result });

/** Validate (contact the provider) or sync (pull its stations). Inline: can take seconds. */
export function checkProvider(missionId: MissionId, id: string, what: "validate" | "sync") {
  return request(`${base(missionId)}/${encodeURIComponent(id)}/${what}`, checked, {
    method: "POST",
    body: {},
  });
}

export async function archiveProvider(missionId: MissionId, id: string, reason: string) {
  const r = await request(`${base(missionId)}/${encodeURIComponent(id)}/archive`, one, {
    method: "POST",
    body: { reason },
  });
  return r.ok ? { ok: true as const, value: r.value.provider } : r;
}
