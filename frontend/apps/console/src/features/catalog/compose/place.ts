/**
 * D4 (#545, setup.md › Mission compositions): a catalog's place in a composition. On the wire a
 * place is a plain absolute mount ("/" or "/payload/eps"); on screen it's shown without the
 * leading slash, and "/" reads as the top. These checks are hints only: the server's refusal codes
 * are what the screen words (console), and the numbers follow the server's documented bounds.
 */

/** setup.md: at most four segments below the top. */
export const MAX_PLACE_SEGMENTS = 4;
/** setup.md: at most eight catalogs in one composition. */
export const MAX_CATALOGS = 8;
const SEGMENT = /^[A-Za-z0-9_-]+$/;

export const TOP = "/";

/** The mount to send for what a person typed: the leading slash added, a trailing one dropped. */
export function toMount(text: string): string {
  const parts = text.trim().replace(/^\/+/, "").replace(/\/+$/, "");
  return parts === "" ? TOP : `/${parts}`;
}

/** A mount as the field shows it: `payload/eps`, or "" for the top. */
export const placeText = (mount: string) => (mount === TOP ? "" : mount.replace(/^\//, ""));

export type PlaceHint = "invalid" | "too_deep";

/** Why a typed place won't be accepted, as a hint before the server checks it; null when fine. */
export function placeHint(text: string): PlaceHint | null {
  const mount = toMount(text);
  if (mount === TOP) return null;
  const segments = mount.slice(1).split("/");
  if (segments.some((s) => !SEGMENT.test(s))) return "invalid";
  return segments.length > MAX_PLACE_SEGMENTS ? "too_deep" : null;
}

export const PLACE_HINT_WORDS: Readonly<Record<PlaceHint, string>> = {
  invalid:
    "A place is a path of names made of letters, digits, - and _, separated by /, like payload/eps.",
  too_deep: `A place can be at most ${MAX_PLACE_SEGMENTS} levels deep.`,
};
