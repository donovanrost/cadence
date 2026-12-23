/**
 * Composable runtime readers for external data (HTTP bodies, channel payloads, storage).
 * A reader either returns a value that satisfies its static type or throws DecodeError
 * with the JSON path of the first violation. Static types are inferred from readers so
 * each accepted shape has one definition: `type Session = Decoded<typeof session>`.
 */
import { toRaw } from "vue";

export class DecodeError extends Error {
  readonly path: string;
  constructor(path: string, expected: string) {
    super(`${path || "<root>"}: expected ${expected}`);
    this.name = "DecodeError";
    this.path = path;
  }
}

export type Reader<T> = (value: unknown, path?: string) => T;
export type Decoded<R> = R extends Reader<infer T> ? T : never;

const at = (path: string | undefined, key: string | number) =>
  typeof key === "number" ? `${path ?? ""}[${key}]` : path ? `${path}.${key}` : key;

const isRecord = (value: unknown): value is Readonly<Record<string, unknown>> =>
  value !== null && typeof value === "object" && !Array.isArray(value);

export const string: Reader<string> = (value, path = "") => {
  if (typeof value !== "string") throw new DecodeError(path, "string");
  return value;
};

/** A non-empty string without surrounding whitespace: ids, slugs, codes. */
export const token: Reader<string> = (value, path = "") => {
  const text = string(value, path);
  if (text.length === 0 || text.trim() !== text) throw new DecodeError(path, "token");
  return text;
};

export const number: Reader<number> = (value, path = "") => {
  if (typeof value !== "number" || !Number.isFinite(value))
    throw new DecodeError(path, "finite number");
  return value;
};

export const integer: Reader<number> = (value, path = "") => {
  const n = number(value, path);
  if (!Number.isInteger(n)) throw new DecodeError(path, "integer");
  return n;
};

export const boolean: Reader<boolean> = (value, path = "") => {
  if (typeof value !== "boolean") throw new DecodeError(path, "boolean");
  return value;
};

/** `2026-10-23T02:41:17Z`, `...17.5+02:00`: a date, a time and a zone. */
const STAMP = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}(:?\d{2})?)$/;

/**
 * ISO-8601 timestamp text, kept as text so exact server values survive. It must say its zone
 * (`Z` or an offset): a zone-less time would be read in the viewer's zone and labelled Z (QA-2502).
 */
export const timestamp: Reader<string> = (value, path = "") => {
  const text = string(value, path);
  if (!STAMP.test(text) || Number.isNaN(Date.parse(text)))
    throw new DecodeError(path, "ISO-8601 timestamp with an offset");
  return text;
};

export const literal =
  <const T extends string | number | boolean>(expected: T): Reader<T> =>
  (value, path = "") => {
    if (value !== expected) throw new DecodeError(path, JSON.stringify(expected));
    return expected;
  };

export const oneOf =
  <const T extends readonly string[]>(values: T): Reader<T[number]> =>
  (value, path = "") => {
    const found = values.find((candidate) => candidate === value);
    if (found === undefined) throw new DecodeError(path, `one of ${values.join("|")}`);
    return found;
  };

/**
 * A closed vocabulary that tolerates the server growing it: known values decode to the union,
 * any other string to the literal `"unrecognized"`, so one new server value never fails a whole
 * read (the chain_head / #71 lesson). Non-strings still fail. Use `knownText` instead when the
 * screen should show the server's raw word for a value it doesn't know (typing plan §12 A0).
 */
export const known =
  <const T extends readonly string[]>(values: T): Reader<T[number] | "unrecognized"> =>
  (value, path = "") => {
    const text = string(value, path);
    const found = values.find((candidate) => candidate === text);
    if (found !== undefined) return found;
    reportUnrecognized(path, text);
    return "unrecognized";
  };

/**
 * A server value outside a closed vocabulary, with its raw text kept for display. An object, so a
 * `knownText()` result can never widen back to `string`: comparing it with a misspelled literal
 * is a compile error, and a switch over the known values must handle this case too.
 */
export type Unrecognized = Readonly<{ unrecognized: string }>;

/** Like `known`, but an unknown value keeps its raw text: `{ unrecognized: "<raw>" }`. */
export const knownText =
  <const T extends readonly string[]>(values: T): Reader<T[number] | Unrecognized> =>
  (value, path = "") => {
    const text = string(value, path);
    const found = values.find((candidate) => candidate === text);
    if (found !== undefined) return found;
    reportUnrecognized(path, text);
    return Object.freeze({ unrecognized: text });
  };

/** True for a value in the vocabulary; narrows away `Unrecognized`. */
export const isKnown = <T extends string>(value: T | Unrecognized): value is T =>
  typeof value === "string";

/** The word for a known value, or the server's raw text for an unrecognized one. */
export function vocabularyText<T extends string>(
  value: T | Unrecognized,
  words: Readonly<Record<T, string>>,
): string {
  return isKnown(value) ? words[value] : value.unrecognized;
}

/** Each new server value is reported once per field path (console.warn), so we notice it. */
const reported = new Set<string>();
function reportUnrecognized(path: string, value: string) {
  const key = `${path}=${value}`;
  if (reported.has(key)) return;
  reported.add(key);
  console.warn(`Unrecognized server value ${JSON.stringify(value)} at ${path || "(root)"}`);
}

export const nullable =
  <T>(read: Reader<T>): Reader<T | null> =>
  (value, path = "") =>
    value === null ? null : read(value, path);

/**
 * A list whose length is display, not contract: the first `max` items are read and the rest are
 * left out (reported once in the console), so growth thins a list instead of failing the read. Use
 * it where the payload carries the true count; a list the screen must see whole stays `array`.
 */
export const capped =
  <T>(read: Reader<T>, max: number, label: string): Reader<readonly T[]> =>
  (value, path = "") => {
    if (!Array.isArray(value)) throw new DecodeError(path, "array");
    if (value.length > max)
      console.warn(`${label}: ${value.length} items, only the first ${max} are shown`);
    return value.slice(0, max).map((item: unknown, index) => read(item, at(path, index)));
  };

const omittedCounts = new WeakMap<object, number>();

/** How many items the server sent past a `cut` list's cap; 0 for a list that was read whole. */
export const omittedOf = (list: readonly unknown[]): number =>
  // A list that went through a reactive wrapper (props, a deep ref) is the proxy of the one cut.
  omittedCounts.get(toRaw(list)) ?? 0;

/** How many items the server holds for a `cut` list: the ones read plus the ones left out. */
export const cutTotal = (list: readonly unknown[]): number => list.length + omittedOf(list);

/** " (first N of M)" after a list drawn as text when the reader cut it; "" for a whole list. */
export const cutSuffix = (list: readonly unknown[]): string =>
  omittedOf(list) > 0 ? ` (first ${list.length} of ${cutTotal(list)})` : "";

/**
 * A cut list of words as one run of text: when the reader left some out, it says how many follow
 * ("A, B (first 2 of 5)"), so a thinned list never reads as the whole (QA-2416).
 */
export const joinCut = (list: readonly string[], separator = ", "): string => {
  const omitted = omittedOf(list);
  const text = list.join(separator);
  return omitted > 0 ? `${text} (first ${list.length} of ${list.length + omitted})` : text;
};

/** Records, on a list built from a cut one, how many items the server sent past the cap (a patched copy keeps the count). */
export const withOmitted = <T extends readonly unknown[]>(list: T, omitted: number): T => {
  if (omitted > 0) omittedCounts.set(list, omitted);
  return list;
};

/**
 * Like `capped`, but the count of the items left out is kept with the list (`omittedOf`), so the
 * screen can say "first N of M" instead of showing a short list as if it were whole (QA-2416).
 * The list is a plain array: code that only reads items needs no change.
 */
export const cut =
  <T>(read: Reader<T>, max: number, label: string): Reader<readonly T[]> =>
  (value, path = "") => {
    const items = capped(read, max, label)(value, path);
    if (Array.isArray(value) && value.length > max) omittedCounts.set(items, value.length - max);
    return items;
  };

export const array =
  <T>(read: Reader<T>, max = 10_000): Reader<readonly T[]> =>
  (value, path = "") => {
    if (!Array.isArray(value)) throw new DecodeError(path, "array");
    if (value.length > max) throw new DecodeError(path, `at most ${max} items`);
    return value.map((item: unknown, index) => read(item, at(path, index)));
  };

type Shape = Readonly<Record<string, Reader<unknown>>>;
type FromShape<S extends Shape> = { readonly [K in keyof S]: Decoded<S[K]> };

/** Reads exactly the listed keys. A key absent from the input is passed to its reader as undefined. */
export function object<S extends Shape>(shape: S): Reader<FromShape<S>> {
  return (value, path = "") => {
    if (!isRecord(value)) throw new DecodeError(path, "object");
    const result: Record<string, unknown> = {};
    for (const [key, read] of Object.entries(shape)) result[key] = read(value[key], at(path, key));
    // The decoder core: every key of S was assigned from its own reader above.
    // oxlint-disable-next-line typescript/no-unsafe-type-assertion -- sound by construction (§12 A1)
    return result as FromShape<S>;
  };
}

/** Optional key: absent or undefined reads as undefined; null is not absence. */
export const optional =
  <T>(read: Reader<T>): Reader<T | undefined> =>
  (value, path = "") =>
    value === undefined ? undefined : read(value, path);

/** Discriminated union on `key`; each variant reader receives the whole object. */
export function variant<K extends string, M extends Readonly<Record<string, Reader<unknown>>>>(
  key: K,
  variants: M,
): Reader<Decoded<M[keyof M]>> {
  return (value, path = "") => {
    if (!isRecord(value)) throw new DecodeError(path, "object");
    const tag = value[key];
    const read =
      typeof tag === "string" && Object.hasOwn(variants, tag) ? variants[tag] : undefined;
    if (read === undefined)
      throw new DecodeError(at(path, key), `one of ${Object.keys(variants).join("|")}`);
    // The decoder core: read is one of M's readers, so its output is a member of the union.
    // oxlint-disable-next-line typescript/no-unsafe-type-assertion -- sound by construction (§12 A1)
    return read(value, path) as Decoded<M[keyof M]>;
  };
}

/** Decode at a boundary without throwing. */
export function decode<T>(
  read: Reader<T>,
  value: unknown,
): { ok: true; value: T } | { ok: false; error: DecodeError } {
  try {
    return { ok: true, value: read(value) };
  } catch (error) {
    if (error instanceof DecodeError) return { ok: false, error };
    throw error;
  }
}
