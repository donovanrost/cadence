import { formatCount } from "@/ui";
import { omittedOf } from "./decode.ts";

/**
 * QA-2416: "First 500 of 502 planes." for a list the reader cut, or `undefined` when nothing was
 * left out. For a place that takes a line of text (a select's hint) rather than a note's row
 * (`OmittedNote`), so a thinned list never reads as the whole.
 */
export function firstOfText(list: readonly unknown[], noun: string): string | undefined {
  const omitted = omittedOf(list);
  if (omitted === 0) return undefined;
  return `First ${formatCount(list.length)} of ${formatCount(list.length + omitted)} ${noun}.`;
}
