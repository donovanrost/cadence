import type { MissionId } from "@/api/index.ts";
import {
  decoders,
  jsonObject,
  request,
  spacecraftRef,
  type ApiResult,
  type Decoded,
  decoders as d,
} from "@/api";

/** Requested shapes: docs/apogee/plans/setup-shapes.md §T1/§T2 (final contract in api/setup.md). */
const { array, boolean, integer, known, nullable, object, oneOf, string, token } = decoders;

const direction = oneOf(["inbound", "outbound", "bidirectional"]);

const transport = object({
  id: token,
  display_name: string,
  version: integer,
  origin: oneOf(["direct", "provider_managed"]),
  // free-text: an open vocabulary (transport adapter kinds from the registry), shown as words.
  transport_kind: token,
  direction_capability: direction,
  lifecycle_state: oneOf(["active", "archived"]),
  station: nullable(object({ id: token, display_name: string })),
  routing_rule_count: integer,
});
export type Transport = Decoded<typeof transport>;

const role = oneOf(["primary", "candidate", "contributing"]);

const rule = object({
  id: token,
  display_name: string,
  purpose: nullable(string),
  direction,
  role,
  enabled: boolean,
  spacecraft: spacecraftRef,
  transport: object({ id: token, display_name: string, version: integer }),
});
export type RoutingRule = Decoded<typeof rule>;

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}`;

export const transportsReader = object({ transports: decoders.cut(transport, 5000, "Transports") });

/** Active transports; with `includeArchived`, archived ones too, after them (ux U82, api). */
export async function fetchTransports(
  missionId: MissionId,
  signal: AbortSignal,
  includeArchived = false,
): Promise<ApiResult<readonly Transport[]>> {
  const result = await request(
    `${base(missionId)}/transports${includeArchived ? "?include_archived=true" : ""}`,
    transportsReader,
    { signal },
  );
  return result.ok ? { ok: true, value: result.value.transports } : result;
}

/** A group's rules are read a page at a time; the server's default page size. */
export const RULES_PAGE_LIMIT = 100;

export const rulesReader = object({
  // bound: the request sends limit=RULES_PAGE_LIMIT, 100, within the 500 maximum (apps/cadence_ground_network/lib/cadence/ground_network/comms_directory.ex:27,349)
  rules: array(rule, RULES_PAGE_LIMIT),
  total: integer,
  next_cursor: nullable(string),
});
export type RulesPage = Decoded<typeof rulesReader>;

/** Which rules: one routing group, a transport's direction and role (the groups read is the overview). */
export type RulesKey = Readonly<{
  missionId: MissionId;
  transportId: string;
  direction: Decoded<typeof direction>;
  role: Decoded<typeof role>;
}>;

/** One page of a group's rules after `cursor` (null: the first); the server filters by group. */
export function fetchRoutingRules(
  key: RulesKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<RulesPage>> {
  const query = new URLSearchParams({
    transport_id: key.transportId,
    direction: key.direction,
    role: key.role,
    limit: String(RULES_PAGE_LIMIT),
  });
  if (cursor !== null) query.set("cursor", cursor);
  return request(`${base(key.missionId)}/routing-rules?${query.toString()}`, rulesReader, {
    signal,
  });
}

const group = object({
  transport: object({ id: token, name: string }),
  direction,
  role,
  enabled_count: integer,
  disabled_count: integer,
  spacecraft_count: integer,
});
export type RoutingGroup = Decoded<typeof group>;

export const routingGroupsReader = object({
  groups: decoders.cut(group, 5000, "Routing rule groups"),
});

/** Active rules grouped by transport, direction and role, sorted by transport name. */
export async function fetchRoutingGroups(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<readonly RoutingGroup[]>> {
  const result = await request(`${base(missionId)}/routing-rules/groups`, routingGroupsReader, {
    signal,
  });
  return result.ok ? { ok: true, value: result.value.groups } : result;
}

/** A group's `?group=` query value: transport, direction and role. */
export function groupKey(g: Pick<RoutingGroup, "transport" | "direction" | "role">): string {
  return `${g.transport.id}~${g.direction}~${g.role}`;
}

export function directionLabel(d: Decoded<typeof direction>): string {
  return d === "inbound" ? "Downlink" : d === "outbound" ? "Uplink" : "Both";
}

/** #1257: how a delivery authenticates (setup.md; an absent value reads as plaintext). */
export const deliveryAuths = ["mtls", "plaintext"] as const;

const transportDetail = object({
  id: token,
  version: integer,
  lifecycle_state: oneOf(["active", "archived"]),
  /** #1257: how the provider's deliveries authenticate; null for a direct transport. */
  delivery_auth: nullable(known(deliveryAuths)),
  // Field values are read through the kind schema's paths.
  document: jsonObject,
});
export type TransportDetail = Decoded<typeof transportDetail>;

export function fetchTransport(
  key: Readonly<{ missionId: MissionId; transportId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<TransportDetail>> {
  return request(
    `${base(key.missionId)}/transports/${encodeURIComponent(key.transportId)}`,
    transportDetail,
    { signal },
  );
}

/**
 * Comms parity 2 (lead 11-16): the choices and preview for a provider-managed transport, readers
 * first. api's read over domain's Management.Transports.derive/3, which the transport kind's
 * validation also calls, so the preview and the stored transport can't disagree.
 *
 * services is empty until a provider is chosen, deliveries until a service is; preview is null until
 * all three are, or when derive refuses (then errors carries its field errors).
 */

const choiceShape = {
  id: d.token,
  version: d.integer,
  // free-text: a provider's or profile's display name, shown as written.
  name: d.string,
};

export const choice = d.object(choiceShape);

/**
 * #993 (DECISIONS #115): a delivery the listening transport could use but for the provider's
 * egress addresses is listed with `egress_addresses_ready: false`.
 */

export const delivery = d.object({
  ...choiceShape,
  egress_addresses_ready: d.boolean,
  delivery_auth: d.known(deliveryAuths),
});

/** #993: derive's coded refusals on delivery_profile_ref (setup.md, transport). */
export const egressCodes = [
  "provider_egress_addresses_missing",
  "provider_egress_addresses_too_broad",
  "provider_egress_addresses_invalid",
] as const;

export const codeReader = d.optional(d.nullable(d.knownText(egressCodes)));

const row = d.object({
  // free-text: api's rendered label for a derived setting, shown as written.
  label: d.string,
  // free-text: the setting's rendered value.
  value: d.string,
});

/** The paths derive refuses on (domain); anything else is a general refusal (path null). */
export const providerErrorPaths = [
  "mission_provider_id",
  "mission_provider_version",
  "service_profile_ref",
  "delivery_profile_ref",
] as const;

export const providerOptionsReader = d.object({
  providers: d.cut(choice, 200, "Providers"),
  services: d.cut(choice, 200, "Service profiles"),
  deliveries: d.cut(delivery, 200, "Delivery profiles"),
  preview: d.nullable(
    d.object({
      // bound: derive reports at most one error or row per setting of the transport kind, a schema fixed in code (apps/cadence_ground_network/lib/cadence/ground_network/comms/transport_kinds)
      configuration: d.array(row, 64),
      direction_capability: d.knownText(["inbound", "outbound", "bidirectional"] as const),
      /** #202: a derived listening downlink, which may choose Own or Shared. */
      listener_eligible: d.boolean,
      provider_version: d.integer,
      summary: d.array(row, 16),
    }),
  ),
  // bound: derive reports at most one error or row per setting of the transport kind, a schema fixed in code (apps/cadence_ground_network/lib/cadence/ground_network/comms/transport_kinds)
  errors: d.array(
    d.object({
      path: d.nullable(d.knownText(providerErrorPaths)),
      // free-text: derive's refusal sentence, shown as written.
      message: d.string,
      /** #993: additive; the egress refusals carry one (worded by errorWords). */
      code: codeReader,
    }),
    32,
  ),
});

export type ProviderOptions = Decoded<typeof providerOptionsReader>;

export type ProviderSelection = Readonly<{
  providerId: string | null;
  serviceProfileId: string | null;
  deliveryProfileId: string | null;
}>;

export function fetchProviderOptions(
  key: Readonly<{ missionId: MissionId } & ProviderSelection>,
  signal?: AbortSignal,
): Promise<ApiResult<ProviderOptions>> {
  const query = new URLSearchParams();
  if (key.providerId) query.set("provider_id", key.providerId);
  if (key.serviceProfileId) query.set("service_profile_id", key.serviceProfileId);
  if (key.deliveryProfileId) query.set("delivery_profile_id", key.deliveryProfileId);
  const q = query.toString();
  return request(
    `/missions/${encodeURIComponent(key.missionId)}/config/kinds/transport/provider-options${q ? `?${q}` : ""}`,
    providerOptionsReader,
    signal ? { signal } : {},
  );
}
