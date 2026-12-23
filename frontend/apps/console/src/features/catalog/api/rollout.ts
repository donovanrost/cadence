import { type Decoded, type ApiResult, request, decoders } from "@/api/index.ts";

const { integer, nullable, object, string, token } = decoders;

const revisionRef = object({ id: token, number: integer, label: nullable(string) });

/** api 34b8cc27 (setup.md "…/rollout"): what staging this revision on each profile would move. */
export const rolloutReader = object({
  revision: revisionRef,
  profiles: decoders.cut(
    object({
      id: token,
      name: string,
      current_revision: nullable(revisionRef),
      spacecraft_count: integer,
      on_current_version: integer,
      on_older_versions: integer,
      override_pinned: integer,
      already_on_revision: integer,
      moves_default: integer,
      moves_all: integer,
    }),
    1000,
    "Rollout profiles",
  ),
  unprofiled_count: integer,
});

export type Rollout = Decoded<typeof rolloutReader>;

export function fetchRollout(
  key: Readonly<{ missionId: string; revisionId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<Rollout>> {
  const mission = encodeURIComponent(key.missionId);
  const revision = encodeURIComponent(key.revisionId);
  return request(`/missions/${mission}/catalog/revisions/${revision}/rollout`, rolloutReader, {
    signal,
  });
}
