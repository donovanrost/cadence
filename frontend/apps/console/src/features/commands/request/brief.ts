import { formatDayTime } from "@/ui";
import type { Brief } from "../groups/api/index.ts";

export type ArgChange = Readonly<{
  name: string;
  to: string;
  /** "1", "1 ×6 · 0 ×2 · no value yet ×2", or null when no target has a known current value. */
  from: string | null;
  note: string | null;
}>;

/** One argument across targets: requested value, current values tallied, and why one is missing. */
export function argChanges(briefs: readonly Brief[]): ArgChange[] {
  const first = briefs[0];
  if (!first) return [];
  return first.arguments.map((arg, i) => {
    const per = briefs.map((b) => b.arguments[i]);
    const basis = per.find((a) => a)?.current_basis ?? "none";
    if (basis === "none")
      return { name: arg.name, to: arg.value_json, from: null, note: "no current value known" };
    if (basis === "unavailable")
      return {
        name: arg.name,
        to: arg.value_json,
        from: null,
        note: "current value can't be read: the request's revision isn't active",
      };
    const tally = new Map<string, number>();
    for (const a of per) {
      const v =
        a?.current?.value_json ?? (a?.current?.reason === "no_sample" ? "no value yet" : "unknown");
      tally.set(v, (tally.get(v) ?? 0) + 1);
    }
    const entries = [...tally.entries()].sort((x, y) => y[1] - x[1]);
    const from =
      entries.length === 1 && entries[0]
        ? entries[0][0]
        : entries.map(([v, n]) => `${v} ×${n}`).join(" · ");
    return { name: arg.name, to: arg.value_json, from, note: null };
  });
}

/**
 * "EARENDIL-117 was set to {"mode":1} on 14 Sep 10:02Z by Mira K. This overwrites that." for
 * targets whose newest prior request that reached them (reached_target true) set other values.
 */
export function overwriteCallouts(
  briefs: readonly Brief[],
  argsJson: string,
  nameOf: (spacecraftId: string) => string,
  max = 3,
): string[] {
  const norm = (j: string) => j.replace(/\s+/g, "");
  const hits = briefs.flatMap((b) => {
    // Only a release that reached this target set it (#38: one that went elsewhere never did).
    const prior = b.prior_requests.find((p) => p.reached_target === true);
    return prior && norm(prior.arguments_json) !== norm(argsJson) ? [{ b, prior }] : [];
  });
  const lines = hits
    .slice(0, max)
    .map(
      ({ b, prior }) =>
        `${nameOf(b.spacecraft_id)} was set to ${prior.arguments_json} on ${formatDayTime(new Date(prior.requested_at))}${prior.requested_by?.name ? ` by ${prior.requested_by.name.replace(/[.]+$/, "")}` : ""}. This overwrites that.`,
    );
  return hits.length > max
    ? [...lines, `And ${hits.length - max} more targets set differently before.`]
    : lines;
}
