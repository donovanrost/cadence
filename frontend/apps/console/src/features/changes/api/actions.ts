import { type MissionId, decoders, type ApiResult, request, type Decoded } from "@/api/index.ts";
import { changeSetStates } from "../shapes.ts";
import { type Preview, previewReader } from "../preview.ts";
import { type SubmitResult, submitReader } from "../submitResult.ts";

const { array, integer, object, token } = decoders;

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/config`;

const versionResult = object({
  change_set_id: token,
  version: integer,
  state: decoders.known(changeSetStates),
});

export function previewChangeSet(
  key: Readonly<{ missionId: MissionId; changeSetId: string; version: number }>,
  signal: AbortSignal,
): Promise<ApiResult<Preview>> {
  return request(
    `${base(key.missionId)}/change-sets/${encodeURIComponent(key.changeSetId)}/preview`,
    previewReader,
    { method: "POST", body: {}, signal },
  );
}

export function withdrawChange(missionId: MissionId, changeId: string) {
  return request(
    `${base(missionId)}/changes/${encodeURIComponent(changeId)}/withdraw`,
    versionResult,
    {
      method: "POST",
      body: {},
    },
  );
}

export function discardChangeSet(
  missionId: MissionId,
  changeSetId: string,
  expectedVersion: number,
) {
  return request(
    `${base(missionId)}/change-sets/${encodeURIComponent(changeSetId)}/discard`,
    object({
      change_set_id: token,
      version: integer,
      state: decoders.known(changeSetStates),
      remaining: decoders.optional(integer),
    }),
    { method: "POST", body: { expected_version: expectedVersion } },
  );
}

export function submitChangeSet(
  missionId: MissionId,
  changeSetId: string,
  body: Readonly<{ reason: string; expected_version: number; acknowledged_holds: boolean }>,
): Promise<ApiResult<SubmitResult>> {
  return request(
    `${base(missionId)}/change-sets/${encodeURIComponent(changeSetId)}/submit`,
    submitReader,
    { method: "POST", body },
  );
}

export function reviewChangeSet(
  missionId: MissionId,
  changeSetId: string,
  body: Readonly<{ decision: "approve" | "send_back"; comment: string; expected_version: number }>,
): Promise<ApiResult<SubmitResult>> {
  return request(
    `${base(missionId)}/change-sets/${encodeURIComponent(changeSetId)}/review`,
    submitReader,
    { method: "POST", body },
  );
}

export type StageOp = Readonly<{
  kind:
    | "ground_station"
    | "transport"
    | "spacecraft"
    | "spacecraft_profile"
    | "spacecraft_override"
    | "spacecraft_route"
    | "source_endpoint";
  action: "create" | "update" | "delete";
  entity_id?: string;
  document?: Readonly<Record<string, unknown>>;
  changes?: readonly Readonly<{ path: string; value: unknown }>[];
  options?: Readonly<Record<string, unknown>>;
}>;

export const stageResultReader = object({
  change_set_id: token,
  change_id: token,
  version: integer,
  staged_count: integer,
  base_revision: integer,
  // bound: @max_ops 1_000 ops per stage (apps/cadence_fleet/lib/cadence/fleet/change_sets/staging.ex:23,36)
  entity_ids: array(token, 5000),
});

export type StageResult = Decoded<typeof stageResultReader>;

/** Stage one change (any number of ops) into the mission's open change set. */
export function stageChange(
  missionId: MissionId,
  body: Readonly<{
    summary: string;
    source: Readonly<Record<string, unknown>>;
    ops: readonly StageOp[];
  }>,
): Promise<ApiResult<StageResult>> {
  return request(`${base(missionId)}/stage`, stageResultReader, { method: "POST", body });
}

/** Dry run of unstaged ops (nothing written): per-op validation and conflicts, by op index. */
export function previewOps(
  key: Readonly<{ missionId: MissionId; ops: readonly StageOp[] }>,
  signal: AbortSignal,
): Promise<ApiResult<Preview>> {
  return request(`${base(key.missionId)}/preview`, previewReader, {
    method: "POST",
    body: { ops: key.ops },
    signal,
  });
}
