/** "0A 00 07": bytes in pairs, at most `max` shown. */
export function hexBytes(hex: string, max = 32): string {
  const pairs = hex.toUpperCase().match(/.{1,2}/g) ?? [];
  const shown = pairs.slice(0, max).join(" ");
  return pairs.length > max ? `${shown} …` : shown;
}
