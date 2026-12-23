/** The errors a visit is expected to meet: judged ignorable by `judge.ts`, hidden from the report's cause lists. */
export function expectedNoise(gateExpected: boolean, persona: string, text: string): boolean {
  // A predicted gate is a 403 the page was meant to meet, and an anonymous visitor's session probe
  // is a 401: the response and the browser's own "Failed to load resource" line for it are expected.
  return (
    (gateExpected && /-> 403$|status of 403/.test(text)) ||
    (persona === "anonymous" && /-> 401$|status of 401/.test(text))
  );
}
