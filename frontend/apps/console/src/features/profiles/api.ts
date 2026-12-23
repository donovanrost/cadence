import type { MissionId } from "@/api/index.ts";
import {
  actor,
  decoders,
  orNull,
  request,
  requestPageMeta,
  type ApiResult,
  type Decoded,
  type Page,
  type Reader,
  spacecraftRef,
} from "@/api";
import { formatShort } from "@/ui";
import { compositionKey, type Composition } from "@/features/catalog/composition.ts";

/** Contract: docs/apogee/api/setup.md, `GET /api/v1/missions/:mission_id/profiles`. */
const { array, boolean, cut, integer, nullable, object, oneOf, string, timestamp, token } =
  decoders;
/**
 * The catalog revision a profile's latest version sets (setup.md): number and label are null when
 * the revision isn't among the mission's (#246; #247: the detail read sent only its id).
 */
export const catalogRevision = object({
  id: token,
  number: orNull(integer),
  label: orNull(string),
});
export type CatalogRevision = Decoded<typeof catalogRevision>;
/** "rev 4", or null when the server couldn't number it. */
export const catalogRevText = (r: CatalogRevision): string | null =>
  r.number === null ? null : `rev ${r.number}`;

export type EnumValue = Readonly<{ value: string; label: string }>;

export type ProfileSummary = Readonly<{
  id: string;
  name: string;
  version: number;
  downlinkProtocol: EnumValue;
  uplinkProtocol: EnumValue;
  packetProtocol: EnumValue;
  catalogRevision: CatalogRevision | null;
  /** D2 (#581; U109): the composition behind the catalog revision; composed only after D4. */
  composition: Composition | null;
  spacecraftCount: number;
  /** Subset of spacecraftCount pinned below `version`. */
  spacecraftOnOlderVersions: number;
  /** Asked of api (Profile.md list); null until the list sends them. */
  overrideCount: number | null;
  lastChange: LastChange | null;
}>;

/** The detail's `profile.last_change`: `r5` with change sets, else `v4 · 10-19 02:29Z by …`. */
export type LastChange = Readonly<{
  version: number;
  revision: number | null;
  at: string;
  actor: Readonly<{ name: string | null }> | null;
}>;
const lastChange = nullable(
  object({
    version: integer,
    revision: nullable(integer),
    at: decoders.timestamp,
    actor: nullable(actor),
  }),
);
const optionalOf =
  <T>(read: Reader<T>): Reader<T | null> =>
  (value, path) =>
    value === undefined ? null : read(value, path);

const enumValue = object({ value: token, label: string });
const count: Reader<number> = (value, path = "") => {
  const n = integer(value, path);
  if (n < 0) throw new decoders.DecodeError(path, "non-negative integer");
  return n;
};

const profile: Reader<ProfileSummary> = (value, path = "") => {
  const raw = object({
    id: token,
    name: string,
    version: integer,
    downlink_protocol: enumValue,
    uplink_protocol: enumValue,
    packet_protocol: enumValue,
    catalog_revision: nullable(catalogRevision),
    composition: compositionKey,
    spacecraft_count: count,
    spacecraft_on_older_versions: count,
    override_count: optionalOf(count),
    last_change: optionalOf(lastChange),
  })(value, path);
  if (raw.version < 1) throw new decoders.DecodeError(`${path}.version`, "version ≥ 1");
  if (raw.spacecraft_on_older_versions > raw.spacecraft_count)
    throw new decoders.DecodeError(`${path}.spacecraft_on_older_versions`, "≤ spacecraft_count");
  return {
    id: raw.id,
    name: raw.name,
    version: raw.version,
    downlinkProtocol: raw.downlink_protocol,
    uplinkProtocol: raw.uplink_protocol,
    packetProtocol: raw.packet_protocol,
    catalogRevision: raw.catalog_revision,
    composition: raw.composition ?? null,
    spacecraftCount: raw.spacecraft_count,
    spacecraftOnOlderVersions: raw.spacecraft_on_older_versions,
    overrideCount: raw.override_count,
    lastChange: raw.last_change,
  };
};

export const profilesReader: Reader<readonly ProfileSummary[]> = (value, path = "") =>
  object({ profiles: cut(profile, 1000, "Profiles") })(value, path).profiles;

export function fetchProfiles(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<readonly ProfileSummary[]>> {
  return request(`/missions/${encodeURIComponent(missionId)}/profiles`, profilesReader, { signal });
}

/**
 * P7 (#313, ux §10): "CCSDS TM / TC", no arrows. A family both labels share ("CCSDS") is said
 * once; otherwise both labels in full ("CCSDS TM / Custom TC").
 */
export function protocolLine(p: ProfileSummary): string {
  const down = p.downlinkProtocol.label;
  const up = p.uplinkProtocol.label;
  const [family, downName] = splitFamily(down);
  const [upFamily, upName] = splitFamily(up);
  return family !== null && family === upFamily
    ? `${family} ${downName} / ${upName}`
    : `${down} / ${up}`;
}
const splitFamily = (label: string): readonly [string | null, string] => {
  const at = label.lastIndexOf(" ");
  return at > 0 ? [label.slice(0, at), label.slice(at + 1)] : [null, label];
};

/** Profile.md list: overrides read caution past 10% of the profile's fleet [decision]. */
export const manyOverrides = (p: ProfileSummary) =>
  p.overrideCount !== null && p.spacecraftCount > 0 && p.overrideCount > p.spacecraftCount * 0.1;

/** `r5` with change sets, else `v4 · 10-19 02:29Z` (Profile.md list, as the page subline). */
export function lastChangeText(c: LastChange): string {
  return c.revision !== null ? `r${c.revision}` : `v${c.version} · ${formatShort(new Date(c.at))}`;
}

const raw: Reader<unknown> = (value) => (value === undefined ? null : value);

export const field = object({
  path: string,
  label: string,
  // known, not oneOf: a new field type (handled_apids brought `list`, domain 9251b745) never fails the page.
  type: decoders.known(["integer", "boolean", "enum", "string", "reference", "list"] as const),
  unit: nullable(string),
  // The choices (catalog revisions among them) grow with the catalog: read the first 200.
  enum: nullable(cut(object({ value: raw, label: string }), 200, "Field choices")),
  range: nullable(object({ min: nullable(decoders.number), max: nullable(decoders.number) })),
  default: raw,
  overridable: boolean,
  runtime_impact: oneOf(["generation", "routes", "none"]),
  help: nullable(string),
  value: raw,
  overridden_by: integer,
});

/** Domain P2 (docs/apogee/api/domain.md "P2 additions"), ProfileRouting.rules/overrides. */
export const rule = object({
  id: token,
  label: string,
  name_template: string,
  enabled: boolean,
  // bound: a rule routes through 1 to 64 stations (@max_stations, apps/cadence_fleet/lib/cadence/fleet/spacecraft_types/contracts/spacecraft_type/routing_rule.ex:26,109)
  stations: array(
    object({
      id: token,
      // free-text: a station's short code, an identifier shown as is.
      code: nullable(string),
      name: string,
      transport_id: nullable(token),
    }),
    64,
  ),
  legs: array(
    object({
      direction: oneOf(["downlink", "uplink"]),
      role: decoders.known(["primary", "candidate", "contributing"] as const),
    }),
    20,
  ),
  route_count: integer,
  samples: array(string, 10),
});

/** U79 (api C, additive): a spacecraft's own extra route on this profile, one entry per route. */
export const extraRoute = object({
  spacecraft: spacecraftRef,
  route_id: token,
  name: string,
  station: nullable(
    object({
      id: token,
      // free-text: the station's short code, an identifier (null when the station is gone).
      code: nullable(string),
      name: nullable(string),
    }),
  ),
  legs: array(
    object({
      direction: oneOf(["downlink", "uplink"]),
      role: oneOf(["primary", "candidate", "contributing"]),
    }),
    2,
  ),
});

export const override = object({
  spacecraft: spacecraftRef,
  section: token,
  path: string,
  profile_value: raw,
  spacecraft_value: raw,
  // free-text: the reason a person gave for the override.
  reason: nullable(string),
  since_revision: nullable(integer),
  set_at: nullable(timestamp),
  actor: orNull(actor),
  redundant: boolean,
  /** D2 (#581; U109): for a catalog_revision_id override, the composition behind the revision it sets. */
  composition: compositionKey,
});

/** The shared entity (typing §12 A5). */
const actorName = orNull(actor);

export const profileDetailReader = object({
  profile: object({
    id: token,
    name: string,
    version: integer,
    catalog_revision: nullable(catalogRevision),
    /** D2 (#581; U109): the composition behind the catalog revision. */
    composition: compositionKey,
    protocols: object({ downlink: enumValue, uplink: enumValue, packet: enumValue }),
    last_change: nullable(
      object({ version: integer, revision: nullable(integer), at: timestamp, actor: actorName }),
    ),
  }),
  inherit_count: integer,
  on_older_versions: integer,
  override_count: integer,
  // bound: two fixed sections of the profile schema (apps/cadence_fleet/lib/cadence/fleet/spacecraft_types/contracts/spacecraft_type/schema.ex:26)
  sections: array(
    object({
      key: token,
      label: string,
      // bound: the section's fixed field list (schema.ex:26)
      fields: array(field, 500),
    }),
    50,
  ),
  applications: raw,
  // bound: a profile holds at most 32 routing rules (@max_rules, routing_rule.ex:25,39,47); a cut here would drop rules from the editor's save
  rules: array(rule, 32),
  /** Optional until api serves it (U79 C); absent reads as none. */
  // One entry per extra route of every craft on the profile: read the first 5,000 and count the rest.
  // omitted: ExtraRoutesList.vue draws the note over the routes it is given (OverridesPanel.vue passes this list)
  extra_routes: decoders.optional(cut(extraRoute, 5000, "Extra routes")),
  routing_model: oneOf(["per_spacecraft", "profile"]),
  // A profile's saved versions grow with its history: read the first 500 and count the rest.
  versions: cut(
    object({
      version: integer,
      created_at: timestamp,
      actor: actorName,
      /** api c3b07440d: spacecraft on this version ("12 spacecraft on v5"); optional for older servers. */
      spacecraft_count: decoders.optional(integer),
    }),
    500,
    "Profile versions",
  ),
});

export type ProfileDetail = Decoded<typeof profileDetailReader>;

export function fetchProfileDetail(
  key: Readonly<{ missionId: MissionId; profileId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<ProfileDetail>> {
  return request(
    `/missions/${encodeURIComponent(key.missionId)}/profiles/${encodeURIComponent(key.profileId)}`,
    profileDetailReader,
    { signal },
  );
}

/** One page of a profile's overrides (R95: a profile holds up to one per craft, so a page at a time). */
export const OVERRIDES_PAGE = 100;
// bound: a page of at most 200 (limit 1-200, apps/cadence_workspace/lib/cadence/workspace/profile_detail.ex:77)
const overridesPageReader = object({ overrides: array(override, 200) });
export type OverridesKey = Readonly<{
  missionId: MissionId;
  profileId: string;
  /** Only this spacecraft's overrides, or null for the profile's. */
  spacecraftId: string | null;
}>;

/** `GET …/profiles/:profile_id/overrides` (setup.md): by name, id and path, the whole count in `meta.total`. */
export async function fetchOverridesPage(
  key: OverridesKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<Decoded<typeof override>, Readonly<{ total: number }>>>> {
  const params = new URLSearchParams({ limit: String(OVERRIDES_PAGE) });
  if (cursor !== null) params.set("cursor", cursor);
  if (key.spacecraftId !== null) params.set("spacecraft_id", key.spacecraftId);
  const r = await requestPageMeta(
    `/missions/${encodeURIComponent(key.missionId)}/profiles/${encodeURIComponent(key.profileId)}/overrides?${params.toString()}`,
    overridesPageReader,
    object({ total: integer }),
    { signal },
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.value.overrides, next: r.value.nextCursor, meta: r.value.meta },
  };
}
