import {
  decoders as d,
  spacecraftId as spacecraftIdReader,
  scid as scidReader,
  type Decoded,
  type MissionId,
  type ApiResult,
  type Page,
  requestPageMeta,
} from "@/api/index.ts";

/**
 * #678 (setup.md `GET …/catalog/revisions/:revision_id/spacecraft`): the spacecraft that use one
 * catalog revision, paged by name then id, with the whole count in `meta.total`. A fixed number of
 * queries for any fleet size.
 */
export const usesValues = ["saved", "active"] as const;

export const revisionSpacecraftReader = d.object({
  id: spacecraftIdReader,
  name: d.string,
  scid: d.nullable(scidReader),
  /** Which of the craft's configurations name the revision: its latest saved, its active, or both. */
  // bound: two uses, the latest saved and the active configuration (apps/cadence_fleet/lib/cadence/fleet/catalog_revision_spacecraft.ex)
  uses: d.array(d.known(usesValues), 2),
  /** The craft's latest saved configuration version; null when it has none. */
  configuration_version: d.nullable(d.integer),
});

export type RevisionSpacecraft = Decoded<typeof revisionSpacecraftReader>;

export type RevisionSpacecraftKey = Readonly<{ missionId: MissionId; catalogRevisionId: string }>;

export const USAGE_PAGE = 200;

export async function fetchRevisionSpacecraftPage(
  key: RevisionSpacecraftKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<RevisionSpacecraft, Readonly<{ total: number }>>>> {
  const params = new URLSearchParams({ limit: String(USAGE_PAGE) });
  if (cursor !== null) params.set("cursor", cursor);
  const r = await requestPageMeta(
    `/missions/${encodeURIComponent(key.missionId)}/catalog/revisions/${encodeURIComponent(key.catalogRevisionId)}/spacecraft?${params.toString()}`,
    // bound: limit 1..500 (apps/cadence_web/lib/cadence_web/console/models/catalog_controller.ex:64)
    d.object({ spacecraft: d.array(revisionSpacecraftReader, 500) }),
    d.object({ total: d.integer }),
    { signal },
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.value.spacecraft, next: r.value.nextCursor, meta: r.value.meta },
  };
}
