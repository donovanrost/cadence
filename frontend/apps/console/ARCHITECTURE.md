# Console architecture

The console is Cadence's UI: a Vue 3 single-page app served by Phoenix at `/console/`. Owner:
`console` (docs/TEAM.md). Domain Heads build the screens for their area; console sets the patterns
here and reviews them. Change this file in the same PR as the pattern it describes.

## Where things live

| What                                   | Where                                                                                                                                                                            |
| -------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The app (`@cadence/console`)           | `frontend/apps/console`                                                                                                                                                          |
| Design system (`@cadence/apogee-ui`)   | `frontend/packages/apogee-ui`: tokens and base CSS (`src/styles/`), the `Ap*` components, formatting, the shared clock, focus and announce helpers                               |
| Feature code                           | `src/features/<area>/**`, one directory per area (`now`, `fleet`, `alarms`, `commands`, `contacts`, `telemetry`, `dashboards`, `spacecraft`, `catalog`, `profiles`, `people`, …) |
| Shell, router, API client, live socket | `src/{shell,router,api,live}/**`                                                                                                                                                 |
| Browser tests                          | `e2e/` (Playwright; `e2e/a11y/` holds the axe passes)                                                                                                                            |
| Build output                           | `apps/cadence_web/priv/static/console/` (gitignored)                                                                                                                             |
| Phoenix glue                           | `CadenceWeb.Console.Shell` (serves the index), the `/api/v1` scope, `CadenceWeb.ConsoleSocket` at `/socket`                                                                      |

Features import shared code only through the public entries:

- `@/ui` (`src/ui.ts`): all of `@cadence/apogee-ui` plus `ApRemote`, `OutcomeCallout` and a few
  view helpers.
- `@/api`, `@/live` and `@/shell`.

A feature never imports another feature's internals. If two features need the same thing, promote
it to one of those entries (console reviews).

## Stack

- Vue 3 with `<script setup lang="ts">` and vue-router (typed route names).
- Tailwind v4 through `@tailwindcss/vite`, and Vite+ (`vp`) for dev, build, lint, format and test.
- No Pinia: shared state is a few typed composables, each with an explicit owner.
- No third-party UI kit: `apogee-ui` is ours. Fonts are self-hosted through `@fontsource` (Saira,
  Saira Condensed, Azeret Mono).

The workspace compiler baseline (`frontend/tsconfig.strict.json`), the typed oxlint rules and the
ast-grep rules in `frontend/ast-grep/` all apply. vue-tsc runs on `tsconfig.app.json` with
`checkUnknownComponents`, so a component that is used in a template but not imported is an error.
`strictTemplates` stays off because it also rejects `aria-*`/`data-*` fallthrough on `Ap` components.

## Routing

History mode, base `/console/`. Operational URLs are scoped as `/:org/:mission/...` by slug. The
route tree is in `src/router/index.ts` (`ops-routes.ts`, `setup-routes.ts`). The typed names and
params are in `src/router/route-map*.ts`, and `route-map.test.ts` checks the two against each other.

- Each route record carries `meta: { mode, nav, title }`. `mode` is one of `ops`, `setup`,
  `takeover`, `account` or `admin`, and it picks the rail. `nav` highlights the rail item. `title`
  sets the document title.
- Link by name: `{ name: "ops.now" }`. Inside a mission, `org` and `mission` are inherited.
- Ops screens live under `/:org/:mission/` (now, fleet, alarms, commands, contacts, telemetry,
  timeline). Setup screens live under `/:org/:mission/setup/…`. Org setup lives under
  `/:org/org/…`. Platform admin is `/admin` and account is `/account`.
- `/` redirects to the last mission or the first available one. Unknown slugs and paths render
  the not-found screen inside the shell.

## Data: API client and decoders

- Transport is `request(path, reader, { signal })` and `requestPage(...)` from `@/api`. They send
  same-origin `fetch` with the `x-csrf-token` header on every non-GET request. A response is
  decoded before anything reads it.
- Decoders are the composable readers in `@/api` `decoders` (`object`, `array`, `string`,
  `nullable`, `oneOf`, `known`, `knownText`, …). Static types are inferred from them
  (`type X = Decoded<typeof x>`), so each shape is defined once. A decode failure carries the JSON
  path.
  - Closed vocabularies use `known`/`knownText`, never a plain string (ast-grep:
    `vocabulary-field-decoded-as-text`).
  - Lists that may hold an unreadable item use `perItem`: that item is left out and described,
    and the rest still render.
  - Resource ids are branded types (`missionId`, `scid`, `spacecraftId`, `stationId`), minted only
    by their decoders and param readers.
- Code inside an `api/` folder (or an `api.ts`) never imports its own feature's barrel, and no
  module an api file imports may import that api entry back: a cycle through an api entry can
  leave a reader undefined at load. Put the reader in the api file that owns it, and import
  specific api files, not the barrel, from the feature's other modules. `node tools/import-cycles.ts`
  lists cycles; `test:tools` fails on any through an api entry.
- Results are `ApiResult<T>`: either `{ ok: true, value }` or `{ ok: false, error }`, where `error`
  is a closed union (`unauthenticated`, `forbidden`, `not_found`, `conflict`, `invalid`,
  `unavailable`, `malformed`). Handle it exhaustively. Server error codes are typed (`codeOf`,
  `hasErrorCode`, `fieldErrors`), never compared as text (ast-grep: `error-code-compared-as-text`).
- **Endpoint placement.** Every call to `request`, `requestPage`, `requestPageMeta` or
  `requestWithMeta` lives in a feature's `api.ts` or `api/` folder (or the `src/api` transport
  itself), and nowhere else. Components, composables, `*Reader.ts` and helper files call the
  endpoint function. ast-grep `request-outside-api` enforces it; its `ignores` list is a
  shrink-only baseline mirrored in `migration-baselines.json`.
  - One function per endpoint, with precise types. The function owns the path, the method and the
    body; it returns `Promise<ApiResult<T>>`. Generic paths and `unknown` stay inside `src/api`.
  - **Readers.** A reader used by one endpoint is declared in `api.ts` beside it. A large or
    shared reader may live in a sibling file (`actionQueueReader.ts`, `attention.ts`) that
    `api.ts` imports; the sibling never calls `request`.
  - **Size.** Start with one `api.ts`. At about 300 lines (the cap is 400), turn it into an
    `api/` folder: `api/<resource>.ts` per resource (endpoint functions, with their readers and
    types), and `api/index.ts` that only re-exports. Siblings import `./api/index.ts`, so the
    move changes no import path in the feature. Never put an endpoint function in a non-api file
    to dodge the line cap.
  - **Barrel.** The feature's `index.ts` exports only what other features use, and re-exports
    endpoint functions and types from `./api.ts` (or `./api/index.ts`). Another feature calls
    `fetchX` from the barrel and never declares a second reader for the same endpoint.
  - Shell code that reads the API uses `shell/api.ts`.
- Reads go through `useRemoteQuery(key, fetch)`. It aborts on a key change or unmount, drops stale
  responses, and keeps the last value while it refetches. It exposes a `RemoteState<T>` that a
  screen renders with `<ApRemote :state @retry>`. Refetch on server changes with
  `useMissionInvalidation(missionId, [resources], refetch)`. The reads of a screen that a stream of
  pushes keeps affecting (a craft in contact: the row, history, intervals, alarms, the shell's counts)
  pass `{ together: true }`: they join the screen's live tick (`src/live/tick.ts`), so one push is at
  most one refetch per affected read, all started in the same tick, after the screen is ready, and
  none behind another (QA-12501). A push that only says "heard" patches the row instead of reading it.
- Cursor-paged lists use `usePagedQuery(key, fetchPage, idOf)`: Load more (`more`, `moreBusy`,
  `moreError`), and a live `refetch` that keeps the rows shown (a failure is `refreshError`; say it
  with an always-mounted `role="status"` line). A key that carries a filter (a search box) passes
  `{ scopeOf }`, the key without its filters: a filter change then keeps the rows, `state` stays
  ready and `pending` is set until the new first page lands, so a field above the list never
  unmounts while someone types. Show `pending` as "Updating…". A filter page that fails is the
  state's failure (the old rows don't match the new filter), so render the field outside
  `ApRemote` and outside any `state.status === 'ready'` gate, or it unmounts on that failure.

## Session, scope and auth

- Phoenix serves `/console/*` only to an authenticated session. Signed out, the browser goes to
  `/sign-in` and comes back afterwards. `/api/v1/*` answers with JSON 401 instead of
  redirecting, and the client turns that into a full-page redirect.
- On boot the app reads the session (user, organizations with missions, capabilities, CSRF token,
  socket path). The shell shows a boot state until the session is read.
- `useSession()`, `hasCapability()` and `useMissionScope()` (from `@/shell`) give
  `{ organization, mission }`, with ids for API calls and slugs for links. The scope is computed
  from the route, never copied.
- The server checks org/mission scope and authorization on every endpoint. A client capability
  check only hides an affordance.

## Live data

- There is one Phoenix socket per tab (`src/live/socket.ts`), started by `App.vue` after the
  session is read. Channels are joined with `useChannelSubscription` or `useChannelEvent`, and
  their payloads are decoded like HTTP responses.
- `useConnection()` reports `connecting`, `live` or `offline`. When the connection isn't `live`,
  show the data as stale, never as nominal ("truth before calm").

## Screen ready

Every navigation ends in one mark, `body[data-screen-ready="<route name>"]`, with
`data-screen-state` (`nominal | degraded | stale`, `never` after 15 s), `data-screen-ms` and
`data-screen-seq` (bumped when a navigation opens its epoch). It is always on, in every build.
A screen is ready when the route resolved, the shell is ready, no read is pending, the first live
frame of a snapshot-on-subscribe channel was applied (or the socket is offline: stale), and all that
held on two consecutive frames. Code: `src/observability/screen/` (`tracker.ts` is the pure state
machine). What you must do:

- `AppShell` and the public layout wrap the `RouterView` in `ScreenScope`. Reads made by components
  below it count; the shell's own reads (top bar, rail, palette) do not.
- Read data through `useRemoteQuery` or `usePagedQuery` (they count themselves). Load nothing with a
  bare `fetch` or `request` in a component, and no `defineAsyncComponent`; the mark would fire early.
- A channel that pushes a snapshot on subscribe passes `firstFrame: true` to `useChannelEvent`
  (or calls `useScreenFrames().begin(label)`), so the screen is not ready before that snapshot.
- Show data you know is old and call `scope.markStale()` (`injectScreenScope()`), so the mark says `stale`.
- A screen not ready after 15 s names what it waits for in `data-screen-pending` and
  `window.__cadenceScreenPending()`. Performance entries: marks `nav-start`, `screen-ready:<route>`,
  `screen-rest:<route>`; measures `screen:<route>`, `screen-rest:<route>` (`screen-rest` ignores the
  first live frame).

## Serving

- Built: `vp build` writes `index.html` and hashed `assets/` to
  `apps/cadence_web/priv/static/console/`. Phoenix serves the assets and returns the index for
  every `/console/*` path, adding `<meta name="csrf-token">`.
- Dev: Phoenix stays the page origin, with no proxy. When `config :cadence_web, :console,
dev_server:` is set, `CadenceWeb.Console.Shell` fetches the index from the Vite dev server
  (`127.0.0.1:5181`, base `/console/`) and points its module URLs at it. Cookies, CSRF and the
  socket stay same-origin with Phoenix, while Vite serves the modules and HMR.
- To run it, start Phoenix for your worktree (your own database and port: docs/TEAM.md "Dev stack")
  and, from `frontend/`, run `corepack pnpm --filter @cadence/console dev`. Then sign in at
  `/sign-in` and open `/console/`.

## Building a screen

- One file per screen: `src/features/<area>/<Name>Screen.vue`. Register it in `ops-routes.ts` or
  `setup-routes.ts`, and add it to the route map.
- The shell contract, checked by `e2e/shell.e2e.ts`:
  - one `<header>` showing the org and mission names, a labelled `<nav>`, exactly one `<main>`,
    and **exactly one `<h1>`, rendered by `<ApPageHeader>`**;
  - every `/console/*` path returns the app on reload;
  - no console errors and no app request ≥ 400 on load;
  - axe WCAG 2.1 AA clean.
- Ops screens you act from fit the viewport: `main` has a fixed height and panes scroll
  (`ApPanel pane`). Setup, reading and admin screens scroll `main`.
- Compose `@/ui`: `ApPanel`, `ApTable` (with the `virtual` prop for long lists), `ApListRow`,
  `ApButton`, `ApTag`/`ApStatusMark`, `ApField`/`ApSelect`/`ApTextarea`, `ApSheet`, `ApMenuButton`,
  `ApCallout`, `ApEmptyState` and the rest of `packages/apogee-ui/src`. A component that only one
  feature uses stays in that feature. A new shared primitive goes in `apogee-ui` (console reviews).
  Never build a local copy of one.
- Rows navigate through their Name cell: a `RouterLink` to the row's page, never a whole-row
  click. Secondary actions go in one `ApMenuButton` per row, and only when there are real ones
  beyond View. A row never has several action buttons in one cell.
- Real data only. When the backend lacks something, add the endpoint or show an honest empty state.
  Never ship fixtures or invented numbers.

## Words

The vocabulary and formats are in `docs/apogee/ux/design-language.md` (§4 and §8).

- Speak flight: AOS, LOS, pass, uplink, GO / HOLD / NO-GO. Never "items", "records" or "entities".
- Every target row shows its name and SCID. Never put a dash where an identity belongs. Raw ids
  appear only under "Technical details".
- Times and numbers come only from the `@/ui` formatters (`formatAbsolute`, `formatShort`,
  `formatCountdown`, `formatDuration`, `formatCount`, `plural`) and the shared clock `useNow`.
  Times are UTC with a `Z`, and countdowns use `T−`/`T+` with U+2212. Components never format dates
  themselves.
- Word maps are keyed by the vocabulary's union type (`Record<Union, string>`), so a renamed key is
  a compile error (ast-grep: `word-map-keyed-by-text`). An unknown server word is shown as itself,
  never dropped.
- Headlines state the situation ("3 spacecraft need you"). Buttons are verbs with their scope.
  A disabled action says what blocks it.

## Accessibility

The rules are in `docs/apogee/ux/design-language.md` §6 and `docs/apogee/ux/a11y-checklist.md`.

- State is shown as mark + color + word and must read in grayscale. Status marks are
  `aria-hidden`, and the word next to them carries the meaning.
- Use real elements (`<button>`, `<a>`, inputs from `apogee-ui` with their labels). Every
  icon-only control has an `aria-label`.
- Action menus follow the WAI-ARIA menu button pattern (`ApMenuButton`). Sheets trap focus and
  return it when they close.
- After a removal, focus moves with `focusAfterRemove` or `focusFirstConnected`, never to
  `<body>`. Words that arrive on their own are announced with `announcePolite`.
- Dim marks and chrome, never text: `opacity` on a container that holds text is a bug.

## Scale: 500 spacecraft is the floor

- Never fetch per spacecraft from the client. Ask the server for the aggregate or a page
  (`requestPage`, cursor-based).
- Long lists are paginated or virtualized (`ApTable` `virtual`). Never render 500+ rows into the
  DOM at once.
- Group identical findings by cause into one line. Don't list per spacecraft what a profile rule
  fixes.
- Live updates patch state in place. They never refetch the fleet on every event (see
  `src/live/coalesce.ts`).
- **Only Fleet and Now read the whole fleet** (`useFleetRoster`: a worst-first page, and the compact
  layout of every spacecraft for the matrix and the constellation). The `fleet-roster-outside-fleet-now`
  rule keeps it so. The one other reader of the layout is Compose's target matrix
  (`useFleetLayout`), which reads it once when the operator opens the matrix, not at mount. Every other screen asks for what it names: `useSpacecraftNames` (ids, cached,
  100 a request), `useNamesOnDemand` (a model with ids all over it), `useSpacecraftByScids` (a URL's
  SCIDs), `useFleetRows` (fleet rows by id, for a list that needs plane or contact), one spacecraft
  by `scid:<n>` (`useFleetSpacecraft`), and a search for a picker (`SpacecraftPicker`, an
  `ApCombobox` over `useSpacecraftSearch`, 20 rows and "20 of 312"). The shell reads `/counts` only.

## Checks

From `frontend/`, before a PR (full suites and browser tests run in CI):

```sh
./node_modules/.bin/vp lint
./node_modules/.bin/vp fmt --check
node tools/typecheck-workspace.mjs
corepack pnpm -s lint:structure && corepack pnpm -s test:structure && corepack pnpm -s test:tools
(cd apps/console && ../../node_modules/.bin/vp test --run <touched test files>)
```

`test:tools` includes the 400-line rule with its shrink-only baseline
(`tools/file-lines-baseline.json`). Run a Playwright spec locally only while writing or fixing
that spec.

## Browser telemetry (Faro)

Faro is loaded only when the server rendered `<meta name="cadence-faro">` (`CADENCE_FARO_URL`; never
in production). `main.ts` reads it with `readFaroConfig` (entry chunk, a few hundred bytes) and
starts `import("./observability/faro/start.ts")` without waiting for it; the SDK and OpenTelemetry
are that lazy chunk. `window.__CADENCE_FARO__ = "off"` can only turn it off (the e2e fixture does).
`observability/faro/` has `before-send.ts` (privacy scrubbing, frame URL rewrite for source maps),
`views.ts` (route names) and `screen-sink.ts`, which is registered with `observability/sink.ts`, so
screen-ready results and `errors.ts` reports reach Faro. Faro's own errors instrumentation is not
installed. See `docs/how-to/local-observability-stack.md`.
