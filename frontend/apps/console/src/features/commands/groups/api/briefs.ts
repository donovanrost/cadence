import {
  decoders as d,
  actor,
  type Decoded,
  type MissionId,
  type ApiResult,
  requestPage,
} from "@/api/index.ts";

/**
 * Approve A1 "What changes" (CommandFlow; commanding.md §brief): each argument's requested value
 * against its current value on each target (`1 → 3`, or a histogram when targets differ), and
 * callouts for targets a prior request set differently. Current values exist only where the
 * catalog links the argument to a point; otherwise "no current value known". Values are JSON text.
 */
const briefReader = d.object({
  command_request_id: d.token,
  spacecraft_id: d.token,
  // bound: a request's argument document holds at most 64 arguments (apps/cadence_commanding/lib/cadence/commanding/requests/contracts/argument_document.ex:4)
  arguments: d.array(
    d.object({
      name: d.string,
      value_json: d.string,
      current: d.nullable(
        d.object({
          point: d.nullable(d.string),
          value_json: d.nullable(d.string),
          at: d.nullable(d.timestamp),
          reason: d.nullable(d.knownText(["no_sample", "no_target_spacecraft"] as const)),
        }),
      ),
      current_basis: d.knownText(["state_effect", "none", "unavailable"] as const),
    }),
    200,
  ),
  prior_requests: d.array(
    d.object({
      command_request_id: d.token,
      command_group_id: d.nullable(d.token),
      arguments_json: d.string,
      // Request lifecycle as release / verify report it; any other value keeps the server's word.
      state: d.knownText([
        "requested",
        "queued",
        "released",
        "executed",
        "verified",
        "failed",
        "canceled",
        "rejected",
        "expired",
      ] as const),
      requested_at: d.timestamp,
      requested_by: d.nullable(actor),
      /** 488f867e: true = its latest release went over a contact serving only this target. */
      reached_target: d.optional(d.nullable(d.boolean)),
    }),
    5,
  ),
});

export type Brief = Decoded<typeof briefReader>;

/** One page of a group's briefs: each stack position's briefs, one per target of the page. */
const groupBriefsReader = d.object({
  // bound: positions: at most 16 stacked commands (apps/cadence_commanding/lib/cadence/commanding/command_groups/validation.ex:32); briefs: limit at most 100 (apps/cadence_commanding/lib/cadence/commanding/queue/brief.ex:38)
  positions: d.array(d.object({ position: d.integer, briefs: d.array(briefReader, 100) }), 1_000),
});

/** How many targets' briefs one read returns (the server's most is 100). */
export const BRIEF_TARGETS = 40;

/**
 * A1 briefs for a group's first BRIEF_TARGETS targets at the given stack positions: one request
 * however many targets and positions (commanding.md `GET /command-groups/:id/briefs`).
 */
export async function fetchGroupBriefs(
  missionId: MissionId,
  groupId: string,
  positions: readonly number[],
  signal?: AbortSignal,
): Promise<ApiResult<Map<number, readonly Brief[]>>> {
  const params = new URLSearchParams({
    limit: String(BRIEF_TARGETS),
    positions: positions.join(","),
  });
  const r = await requestPage(
    `/missions/${encodeURIComponent(missionId)}/command-groups/${encodeURIComponent(groupId)}/briefs?${params.toString()}`,
    groupBriefsReader,
    signal ? { signal } : {},
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: new Map(r.value.value.positions.map((p) => [p.position, p.briefs])),
  };
}
