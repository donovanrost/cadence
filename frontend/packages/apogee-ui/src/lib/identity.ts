/**
 * Spacecraft identity words, once (design-language §4: name + SCID on every target row, never a
 * dash where an identity belongs; §8: plane/slot as `P07 · slot 12`).
 */

/** What a craft the console cannot name is called (U25: never its id, never a dash). */
export const UNKNOWN_SPACECRAFT = "Unknown spacecraft";

type Maybe<T> = T | null | undefined;

const two = (n: number) => String(n).padStart(2, "0");

/** A craft's name, trimmed; "Unknown spacecraft" when it has none. */
export function craftName(name: Maybe<string>): string {
  return name?.trim() || UNKNOWN_SPACECRAFT;
}

/** `SCID 312`, or null when the craft has no SCID yet. */
export function scidLabel(scid: number): string;
export function scidLabel(scid: Maybe<number>): string | null;
export function scidLabel(scid: Maybe<number>): string | null {
  return scid == null ? null : `SCID ${scid}`;
}

/**
 * `EARENDIL-312 · SCID 312` for a row, option or title; `EARENDIL-312 (SCID 312)` with "sentence"
 * for a craft named inside running words. The name alone without an SCID; "Unknown spacecraft ·
 * SCID 312" without a name.
 */
export function craftLabel(
  sc: Readonly<{ name?: Maybe<string>; scid?: Maybe<number> }>,
  form: "row" | "sentence" = "row",
): string {
  const scid = scidLabel(sc.scid);
  const name = craftName(sc.name);
  if (scid === null) return name;
  return form === "sentence" ? `${name} (${scid})` : `${name} · ${scid}`;
}

/** `P02`, or null when there is no plane. */
export function planeCode(plane: number): string;
export function planeCode(plane: Maybe<number>): string | null;
export function planeCode(plane: Maybe<number>): string | null {
  return plane == null ? null : `P${two(plane)}`;
}

/** `Plane 02`, or null when there is no plane. */
export function planeWord(plane: number): string;
export function planeWord(plane: Maybe<number>): string | null;
export function planeWord(plane: Maybe<number>): string | null {
  return plane == null ? null : `Plane ${two(plane)}`;
}

/** `P02 · slot 03`; `P02` without a slot; null without a plane. */
export function planeSlotLabel(
  sc: Readonly<{ plane?: Maybe<number>; slot?: Maybe<number> }>,
): string | null {
  const plane = planeCode(sc.plane);
  if (plane === null) return null;
  return sc.slot == null ? plane : `${plane} · slot ${two(sc.slot)}`;
}
