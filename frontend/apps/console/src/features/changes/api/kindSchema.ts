import {
  type Reader,
  type Decoded,
  DecodeError,
  decoders,
  type MissionId,
  type ApiResult,
  request,
} from "@/api/index.ts";

const { array, boolean, nullable, number, object, optional, string, token } = decoders;

const raw: Reader<unknown> = (value) => (value === undefined ? null : value);

const condition = object({ path: string, equals: raw });

// bound: the kind's schema is authored in code (apps/cadence_fleet/lib/cadence/fleet/config_kind_schema.ex)
const allConditions = object({ all: array(condition, 20) });

/**
 * One condition, or (U83, a transport's listener) `{all: [...]}`: shown when every one holds.
 * An empty list is refused, not read as always shown (lead).
 */
const visibleWhen: Reader<Decoded<typeof condition> | Decoded<typeof allConditions>> = (
  value,
  path = "",
) => {
  if (typeof value !== "object" || value === null || !Object.hasOwn(value, "all"))
    return condition(value, path);
  const read = allConditions(value, path);
  if (read.all.length === 0)
    throw new DecodeError(path ? `${path}.all` : "all", "at least 1 condition");
  return read;
};

export const schemaFieldReader = object({
  path: string,
  label: string,
  // known, not oneOf (lead): a new field type reads as text instead of failing the whole schema.
  type: decoders.known([
    "integer",
    "number",
    "boolean",
    "enum",
    "string",
    // api fa7e9e463: multi-line text (a derived point's expression).
    "text",
    "reference",
    "datetime",
    "time",
    "list",
    // domain (comms parity 4): a JSON object (a ground station's metadata); default {}.
    "json",
  ] as const),
  unit: nullable(string),
  // bound: the kind's schema is authored in code (apps/cadence_fleet/lib/cadence/fleet/config_kind_schema.ex)
  enum: nullable(array(object({ value: raw, label: string }), 200)),
  range: nullable(object({ min: optional(nullable(number)), max: optional(nullable(number)) })),
  default: raw,
  required: boolean,
  help: nullable(string),
  visible_when: nullable(visibleWhen),
  pattern: optional(nullable(string)),
  /** api fa7e9e463: set on create only (a derived point's id); the edit form leaves it out. */
  create_only: optional(boolean),
});

export const kindSchemaReader = object({
  // free-text: the schema's own kind name, echoed back; templates, requirements and settings build theirs locally.
  kind: token,
  // bound: the kind's schema is authored in code (apps/cadence_fleet/lib/cadence/fleet/config_kind_schema.ex)
  fields: array(schemaFieldReader, 500),
});

export type KindSchema = Decoded<typeof kindSchemaReader>;

export type EditableKind =
  | "ground_station"
  | "transport"
  | "spacecraft_profile"
  | "spacecraft"
  | "spacecraft_route"
  | "source_endpoint";

export function fetchKindSchema(
  key: Readonly<{ missionId: MissionId; kind: EditableKind }>,
  signal: AbortSignal,
): Promise<ApiResult<KindSchema>> {
  return request(
    `/missions/${encodeURIComponent(key.missionId)}/config/kinds/${key.kind}/schema`,
    kindSchemaReader,
    { signal },
  );
}
