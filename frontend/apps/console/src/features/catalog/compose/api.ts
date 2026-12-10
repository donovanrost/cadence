import {
  decoders as d,
  request,
  requestPageMeta,
  type ApiResult,
  type Decoded,
  type MissionId,
  type Page,
  knownText,
  orNull,
} from "@/api/index.ts";
import { actorKinds } from "@/api/entities.ts";

/**
 * D4 (#545): the mission composition contract (setup.md › Mission compositions). Four reads (each
 * needs `config.stage`), the create op previewed and staged through the change-set API (needs
 * `config.compose` too), and what the preview and an applied answer say about compositions.
 * The wire says layer and mount; the screens say catalog and place (U108, U109).
 */

export const catalogRevision = d.object({
  id: d.token,
  number: d.integer,
  // free-text: the catalog database's name
  database: d.object({ name: d.nullable(d.string) }),
});
export type CatalogRevisionRef = Decoded<typeof catalogRevision>;

const metaReader = d.object({ total: d.integer });
type Meta = Decoded<typeof metaReader>;
const base = (m: MissionId) => `/missions/${encodeURIComponent(m)}/catalog`;

/** A catalog that can go into a composition. */
const layer = d.object({
  layer_id: d.token,
  // free-text: the catalog's name
  name: d.string,
  catalog_revision: catalogRevision,
  suggested_mount: d.nullable(d.string),
  content_sha256: d.string,
});
export type ComposableCatalog = Decoded<typeof layer>;

export type LayersKey = Readonly<{ missionId: MissionId; q: string }>;
export async function fetchLayersPage(
  key: LayersKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<ComposableCatalog, Meta>>> {
  const q = new URLSearchParams();
  if (key.q.trim()) q.set("q", key.q.trim());
  if (cursor !== null) q.set("cursor", cursor);
  const r = await requestPageMeta(
    `${base(key.missionId)}/layers${q.size ? `?${q.toString()}` : ""}`,
    d.object({ layers: d.array(layer, 200) }),
    metaReader,
    { signal },
  );
  return r.ok
    ? {
        ok: true,
        value: { items: r.value.value.layers, next: r.value.nextCursor, meta: r.value.meta },
      }
    : r;
}

export const approvalStates = ["approved", "pending", "rejected", "withdrawn"] as const;
export type CompositionApproval = (typeof approvalStates)[number];

/** A composition row: the list's and the one-composition read's. Its catalogs come '/' first. */
export const compositionRow = d.object({
  composition_id: d.token,
  number: d.integer,
  created_at: d.timestamp,
  created_by: d.object({
    kind: orNull(knownText(actorKinds)),
    id: orNull(d.string),
    // free-text: the actor's display name
    name: d.nullable(d.string),
  }),
  imported_layers: d.array(
    d.object({
      layer_id: d.token,
      mount: d.string,
      content_sha256: d.string,
      /** Null for a reimport no catalog revision names (#1278): said, never an id. */
      catalog_revision: d.nullable(catalogRevision),
    }),
    8,
  ),
  effective_revision_id: d.token,
  approval: d.knownText(approvalStates),
});
export type CompositionRow = Decoded<typeof compositionRow>;

export async function fetchCompositionsPage(
  missionId: MissionId,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<CompositionRow, Meta>>> {
  const r = await requestPageMeta(
    `${base(missionId)}/compositions${cursor === null ? "" : `?cursor=${encodeURIComponent(cursor)}`}`,
    d.object({ compositions: d.array(compositionRow, 50) }),
    metaReader,
    { signal },
  );
  return r.ok
    ? {
        ok: true,
        value: { items: r.value.value.compositions, next: r.value.nextCursor, meta: r.value.meta },
      }
    : r;
}

export function fetchComposition(
  key: Readonly<{ missionId: MissionId; compositionId: string }>,
  signal?: AbortSignal,
): Promise<ApiResult<CompositionRow>> {
  return request(
    `${base(key.missionId)}/compositions/${encodeURIComponent(key.compositionId)}`,
    compositionRow,
    signal ? { signal } : {},
  );
}

/** What a re-key renames (a closed set; points are `parameter`). */
export const identityKinds = [
  "parameter",
  "container",
  "command",
  "algorithm",
  "monitoring_policy",
  "parameter_type",
  "command_type",
  "unit",
] as const;
export type IdentityKind = (typeof identityKinds)[number];
export const identity = d.object({
  kind: d.knownText(identityKinds),
  // free-text: qualified names, shown as written
  from_name: d.string,
  to_name: d.string,
});
export type RenamedIdentity = Decoded<typeof identity>;

export type RekeyKey = Readonly<{
  missionId: MissionId;
  layerId: string;
  from: string;
  to: string;
}>;
export async function fetchRekeyPage(
  key: RekeyKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<RenamedIdentity, Meta>>> {
  const q = new URLSearchParams({ layer: key.layerId, from: key.from, to: key.to });
  if (cursor !== null) q.set("cursor", cursor);
  const r = await requestPageMeta(
    `${base(key.missionId)}/rekey?${q.toString()}`,
    d.object({ identities: d.array(identity, 100) }),
    metaReader,
    { signal },
  );
  return r.ok
    ? {
        ok: true,
        value: { items: r.value.value.identities, next: r.value.nextCursor, meta: r.value.meta },
      }
    : r;
}

/** The create op (configuration lane): which catalogs, at which absolute mounts. */
export type CompositionDraft = readonly Readonly<{ layerId: string; mount: string }>[];
export const compositionOp = (draft: CompositionDraft) =>
  ({
    kind: "mission_model_composition",
    action: "create",
    document: { imported_layers: draft.map((l) => ({ layer_id: l.layerId, mount: l.mount })) },
  }) as const;
