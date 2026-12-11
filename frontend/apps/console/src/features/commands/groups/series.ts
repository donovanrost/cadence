import { craftName } from "@/ui";
import { windowEnd } from "./verifyTimes.ts";
import type { ComparisonSeries, TimeWindow } from "@/ui";
import type { VerifierSeries } from "./api/index.ts";
export type VerifierPoint = NonNullable<VerifierSeries["points"]>[number];

const num = (j: string | null | undefined) => {
  const v = j === null || j === undefined ? NaN : Number(j);
  return Number.isFinite(v) ? v : null;
};

/** The point's name; live falls back to its id when the catalog has none, which reads as noise. */
export function pointName(s: VerifierSeries | null): string {
  const p = s?.point;
  return p && p.name !== p.id ? p.name : "the verifier point";
}

const hasNumbers = (s: VerifierSeries) =>
  s.targets.some((t) => t.samples.some((p) => num(p.value_json) !== null));

/** Why there's no plot, in words; null when there is one. */
export function notPlottable(s: VerifierSeries): string | null {
  if (!s.point)
    return s.reason === "no_verifier"
      ? "Not plottable: this command has no verifier"
      : "Not plottable: verified by uplink acknowledgement only";
  if (s.point.type !== null && s.point.type !== "numeric")
    return `Not plottable: ${pointName(s)} isn't numeric`;
  if (!s.window) return "Nothing to plot until the first uplink is released";
  if (!hasNumbers(s)) return `No readings of ${pointName(s)} in the verify window`;
  return null;
}

/** "02 SET_TEMP · 34 met 8.0 · 1 did not · 3 pending" (CommandFlow U2 header meta). */
export function seriesMeta(s: VerifierSeries): string {
  const v = s.verifier;
  const head = v
    ? `${String(v.position + 1).padStart(2, "0")} ${v.command_name ?? v.command_id}`
    : null;
  const target = s.commanded ? ` ${s.commanded.value_json}` : "";
  const parts = [
    head,
    `${s.summary.met} met${target}`,
    s.summary.not_met ? `${s.summary.not_met} did not` : null,
    s.summary.pending ? `${s.summary.pending} pending${windowEnd(s)}` : null,
  ].filter((p): p is string => p !== null);
  return parts.join(" · ");
}

/** Chart input: targets as faint lines (failed ones brighter), commanded dashed, band dotted. */
export function seriesChart(s: VerifierSeries): {
  window: TimeWindow;
  lines: ComparisonSeries[];
} | null {
  if (notPlottable(s) || !s.window) return null;
  const window = { from: Date.parse(s.window.from), to: Date.parse(s.window.to) };
  const flat = (v: number | null): ComparisonSeries[] =>
    v === null
      ? []
      : [
          {
            points: [
              { t: window.from, min: v, mean: v, max: v },
              { t: window.to, min: v, mean: v, max: v },
            ],
            tone: "readout",
            dash: "dashed",
            name: "Commanded",
          },
        ];
  const lines: ComparisonSeries[] = s.targets.map((t) => ({
    // ux U25 (#237): never the id for a name.
    name: craftName(t.name),
    points: t.samples.flatMap((p) => {
      const v = num(p.value_json);
      return v === null ? [] : [{ t: Date.parse(p.t), min: v, mean: v, max: v }];
    }),
    tone: t.verifier_state === "failed" || t.verifier_state === "timed_out" ? "text-2" : "text-4",
    dash: "solid",
  }));
  const band = [num(s.band?.min_json), num(s.band?.max_json)].flatMap((v) =>
    flat(v).map((l) => ({ ...l, tone: "text-3" as const, dash: "dotted" as const, name: "Band" })),
  );
  return { window, lines: [...lines, ...flat(num(s.commanded?.value_json)), ...band] };
}

/** U51: plot one panel per point when the group's targets watch more than one. */
export const perPoint = (s: VerifierSeries | null) => (s?.points?.length ?? 0) > 1;

/** A point plot's caption: `Mode applied · EARENDIL-001`, or `… · 499 targets` above 3. */
export function pointCaption(p: VerifierPoint, nameOf: (spacecraftId: string) => string): string {
  const n = p.spacecraft_ids.length;
  const who = n <= 3 ? p.spacecraft_ids.map(nameOf).join(", ") : `${n} targets`;
  return [p.verifier_name, who].filter(Boolean).join(" · ");
}

/**
 * The plot's sentence (a11y checklist C, Uplink & verify): the point, the targets it names (up to 3,
 * then "and N more"), and how they came out, zero counts left out. "EPS.VBAT for EARENDIL-001,
 * EARENDIL-002 and 3 more: 4 met, 1 not met."
 */
export function plotSentence(s: VerifierSeries): string {
  const names = s.targets.map((t) => craftName(t.name));
  const shown = names.slice(0, 3);
  const more = s.target_count - shown.length;
  const who =
    shown.length === 0
      ? "no targets"
      : more > 0
        ? `${shown.join(", ")} and ${more} more`
        : shown.length > 1
          ? `${shown.slice(0, -1).join(", ")} and ${shown.at(-1) ?? ""}`
          : (shown[0] ?? "");
  const outcome = [
    s.summary.met ? `${s.summary.met} met` : null,
    s.summary.not_met ? `${s.summary.not_met} not met` : null,
    s.summary.pending ? `${s.summary.pending} pending${windowEnd(s)}` : null,
  ].filter((p): p is string => p !== null);
  return `${pointName(s)} for ${who}${outcome.length ? `: ${outcome.join(", ")}` : ""}.`;
}
