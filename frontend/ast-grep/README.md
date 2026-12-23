# Structural checks

`pnpm lint:structure` tests the rules before scanning the workspace. The root tool test suite
also checks real `.vue` discovery, script injection, exclusions, and source locations using the
pinned CLI. Vue script injection is provided by ast-grep's HTML parser; a second custom
injection would duplicate findings.

All migration exclusions are removed. The general rules cover authored frontend code, including
Vue scripts, and exclude vendored distributions and intentional rule fixtures. Any new authored
file is checked immediately.

These structural checks supplement Vue-aware TypeScript and typed lint. They cannot establish
type relationships, runtime data admission, or lifecycle behavior.

## Typing rules A and B (typing plan §12B, lead 11-15)

`vocabulary-field-decoded-as-text` only checks fields _named_ like a vocabulary (state, kind,
reason, code…), so enum-like fields under other names slipped past it. Two rules close that gap,
each with a baseline in `migration-baselines.json` that may only shrink:

- **A, `word-map-keyed-by-text`** (ast-grep): a non-empty map typed `Record<string, …>`. Key it
  by the vocabulary's union so a renamed or misspelled key is a compile error. A map that really
  is keyed by open text (HTTP headers, a query-param bag, keyboard keys) takes
  `// keyed-by-text: <why>` on the line above; the reason is required.
- **B, `tools/decoded-text-compared.mjs`** (TypeScript checker, run by `test:structure`): an
  `===` / `!==` or `switch` case against a string literal where the compared property was decoded
  as `token` or `string`, whatever it's named. That includes decoders marked `// free-text:`:
  branching on a field contradicts the claim that it is free text. Decode it with
  `known` / `knownText` (and tell the server side if the vocabulary isn't in the contract yet). A
  comparison against genuinely open text takes `// compared-as-text: <why>` on the line above.
  Baseline: hits per file. **Limit: `.ts` files only; comparisons in Vue SFCs (script blocks and
  templates) aren't checked.**

## Time display (F1)

`hand-rolled-time-format` flags ISO slicing for time display and `toLocale*String` in
`apps/console/src`; use the `@/ui` formatters (`format.ts` in apogee-ui). Its `ignores` list is a
shrink-only baseline mirrored in `migration-baselines.json`. **Limit: only `<script>` code; the same
expressions inside a `.vue` template are not seen.**

## Identity labels (F2c)

`hand-built-identity-label` flags the `"Unknown spacecraft"` literal and `· SCID ${…}` /
`(SCID ${…})` labels built by hand in `apps/console/src`; use `craftName`, `craftLabel` or
`scidLabel` from `@/ui`. Sentences that only mention an SCID are listed in its `ignores`, each with
its reason; that list is not a migration baseline and does not shrink to zero.

## E2E speed rules (QA T2)

Six rules over `apps/console/e2e/**` keep the browser suite fast (the budgets and the reasoning are in
`docs/apogee/qa/e2e.md`, "Speed"). Each fails with what to do instead.

| Rule                      | Bans                                                                                                  | Instead                                                                 |
| ------------------------- | ----------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------- |
| `e2e-no-fixed-wait`       | `page.waitForTimeout(...)`                                                                            | a role or text locator, `waitForScreen`, a specific response            |
| `e2e-no-networkidle`      | the string `networkidle` (`waitForLoadState`, `waitUntil`)                                            | `waitForScreen` (the screen-ready mark)                                 |
| `e2e-no-raw-timer`        | `setTimeout(...)` and `setInterval(...)`, also inside `page.evaluate`                                 | wait for a state; for a push cost, `PerformanceObserver.takeRecords()`  |
| `e2e-no-sign-in-in-tests` | calling `signIn` or `signInByApi`                                                                     | the persona's saved `storageState` (`auth.setup.ts`)                    |
| `e2e-no-raised-timeout`   | `test.setTimeout(...)` and `test.slow()`                                                              | make the test faster                                                    |
| `e2e-test-from-fixtures`  | importing `test` or `expect` from `@playwright/test` in a spec (`*.e2e.ts`, `*.a11y.ts`, `*.perf.ts`) | `support/fixtures.ts` (diagnostics guard, rendering sweep, time budget) |

Ignores. `e2e-no-sign-in-in-tests` skips `auth.setup.ts`, `support/sign-in.ts` and `shell.e2e.ts` (the
spec whose subject is the session); that list is permanent and is not a baseline. The ignores of
`e2e-no-raised-timeout` (`planning-policy.e2e.ts`, `planning-submit-race.e2e.ts`, mutate specs that drive a
long server job) are a shrink-only baseline in `migration-baselines.json`, checked by
`tools/structural-rules.test.mjs`. The other four have no ignores.

**Limit:** ast-grep matches syntax. A wait hidden in a helper that does not itself use a banned call is
not seen; the per-test time budget catches the effect (a slow test). A `while` loop that polls with
`waitForFunction` is not a fixed wait and is allowed.
