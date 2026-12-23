import { formatWeekdayDayMonth } from "@/ui";

/** A craft's name and SCID; `scid` is null for a craft that has none yet. */
export type SpacecraftName = Readonly<{ name: string; scid: number | null }>;

/** `FRI 24 OCT` for header lines; days are UTC (U22 Q1). */
export function dayLabel(day: string): string {
  return formatWeekdayDayMonth(day).toUpperCase();
}
