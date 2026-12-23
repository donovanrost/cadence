# Setup endpoints (Readiness, Spacecraft, Catalog, Profiles, People)

Conventions: [README.md](README.md). Requested shapes: `docs/apogee/plans/setup-shapes.md`.

| Ask | Endpoint | Status |
| --- | --- | --- |
| S | `GET /missions/:mission_id/spacecraft` | **implemented** |
| SN | `GET /missions/:mission_id/spacecraft/names` | **implemented** (#847, `Cadence.Fleet.SpacecraftNames`) |
| R | `GET /missions/:mission_id/readiness` | **implemented** (v1, `Cadence.Workspace.Readiness`; domain extends it for change-set preview) |
| P | `GET /missions/:mission_id/profiles` | **implemented** |
| SD | `GET /missions/:mission_id/spacecraft/:spacecraft_id` | **implemented** |
| PD | `GET /missions/:mission_id/profiles/:profile_id` | **implemented** |
| C1 | `GET /missions/:mission_id/catalog` | **implemented** |
| C3 | `GET /missions/:mission_id/catalog/imports/:import_run_id` | **implemented** |
| C2 | `POST /missions/:mission_id/catalog/imports`, `GET …/catalog/importers` | **implemented** |
| D4 | [Mission compositions](#mission-compositions-d4) | planned (#545) |
| (4) | batch spacecraft validate + create | planned |
| O1 | `GET /organizations/:organization_id/people` | **implemented** |
| O2 | `POST /organizations/:organization_id/invitations` | **implemented** |
| O3 | `GET /organizations/:organization_id/service-identities` | **implemented** |
| O5 | `PUT`/`DELETE /people/:user_id`, `POST /invitations/:id/resend`, `DELETE /invitations/:id` | **implemented** |
| O6 | `POST /service-identities`, `POST /service-identities/:id/rotate`, `DELETE /service-identities/:id` | **implemented** |
| O4 | command policies (as text) | with api-ops (commanding policy, D7) |
| G1, T1, T2 | `GET /missions/:mission_id/ground-stations`, `/transports`, `/routing-rules` | **implemented** |
| kind schema | `GET /missions/:mission_id/config/kinds/:kind/schema` | **implemented** |
| catalog APIDs | `GET /missions/:mission_id/catalog/revisions/:revision_id/apids` | **implemented** (L17) |
| catalog systems | `GET /missions/:mission_id/catalog/revisions/:revision_id/systems` | **implemented** (P5, #1078) |
| revision spacecraft | `GET /missions/:mission_id/catalog/revisions/:revision_id/spacecraft` | **implemented** (#678, `Cadence.Fleet.CatalogRevisionSpacecraft`) |
| change-set lanes | `GET /missions/:mission_id/config?lane=configuration\|monitoring` | **implemented** (#451 slice L; see below) |

## `GET /api/v1/missions/:mission_id/config?lane=`

The head and one lane's staged bar (ADR-020 P3 slice L, #451; ux U108).
- **`lane`** is `configuration` (the default, so a read without it is unchanged) or `monitoring`. Any other value is `422 invalid_lane`.
- **The answer** is `{head, lane, change_set, permissions}`.
  - `change_set` is the lane's active set: configuration's open or in-review set, or monitoring's open set.
  - A monitoring read adds `in_review`, at most 20 of the monitoring sets in review, oldest first, as summaries `{id, state, opened_at, opened_by, submitted_at, submitted_by, reason, staged_count}`, plus `in_review_count` with the total. Read a set in full through `GET …/config/change-sets/:id`. The read takes the same number of queries however many sets are in review.
  - Both lanes share `head`: revisions from both are one sequence.
- **Staging (`POST …/config/stage`)** goes to the lane of its ops' kinds. One request's ops must all be one lane's, or it's `422 mixed_lanes`.
  - Configuration keeps its rules: one set, frozen while in review (`frozen_in_review`).
  - Monitoring stages into its open set, opening one when every monitoring set is in review, so review never pauses the lane.
- **No kind is in the monitoring lane yet.** The limit, alarm-rule and derived-parameter kinds come with slice M.

## `GET /api/v1/missions/:mission_id/spacecraft`

The Setup spacecraft directory, a page at a time (#796). Rows are sorted by `name`, then `id`
(this was `scid`, then `name`, while the directory was unpaged; a SCID sort can't be keyset-paged
with SCIDs missing). Refetch on `invalidate` with `spacecraft`.

Query: `cursor` (the previous page's `meta.next_cursor`, opaque), `limit` (1-500, default 200) and
`q` (case-insensitive: a name or profile name containing it, or a SCID starting with it; up to 100
characters, `%` and `_` are literal). A bad cursor is `422 invalid_params`. The cursor is the last
row's sort key, so a craft added or renamed between pages neither repeats nor skips one that stays.
`meta.next_cursor` is `null` on the last page.

```json
{"data": {"spacecraft": [
  {"id": "spacecraft-earendil-312", "name": "EARENDIL-312", "scid": 312, "norad_id": null,
   "plane": 13, "slot": 12,
   "profile": {"id": "profile-…", "name": "Earendil Block 1", "version": 1},
   "routing_rule_count": 6,
   "ready": true,
   "last_received_at": null}
], "summary": {"total": 1200, "profiles": 3, "without_profile": 0, "without_scid": 0,
   "without_routing_rule": 2, "awaiting_first_aos": 14},
 "telemetry": "ok", "scids_in_use": [312], "next_free_scid": 1},
 "meta": {"next_cursor": "W1siRUFSRU5ESUwtMzEyIiwic3BhY2VjcmFmdC1lYXJlbmRpbC0zMTIiXQ"}}
```

- `summary` (**first page only**, the request with no `cursor`; later pages leave it out, #933):
  the whole mission's counts, counted in the database over every active spacecraft
  whatever the page or `q` (the subtitle's numbers): `total`; `profiles` (distinct profiles bound);
  `without_profile`; `without_scid`; `without_routing_rule` (no active, enabled rule);
  `awaiting_first_aos` (no telemetry receipt, from the same cached receipts as `last_received_at`,
  so it carries the `telemetry` caveat below). `scids_in_use` and `next_free_scid` are also first
  page only and cover the whole mission; `telemetry` is on every page.

- `scids_in_use` (S9, #313; ux U20): every SCID a new spacecraft can't take, as integers, sorted
  ascending and deduplicated. That's the live spacecraft's, **archived ones included** (they keep
  their SCID, and SCIDs are unique per mission), plus every SCID a staged op of the mission's open
  or in-review change set gives a spacecraft (a create, or an update's `scid` change), by any author.
- `next_free_scid`: the lowest of 1..1023 not in `scids_in_use`, so the two can't disagree. It's
  never 0 (0 is still accepted when typed), and `null` when none is free. It's a suggestion: staging
  refuses a SCID another staged op holds (`invalid_op` on `scid`, details `{scid, spacecraft_name,
  source: "staged" | "request"}`), and preview/apply refuses a live one.
- Neither field is refreshed by staging: staging invalidates `configuration`, not `spacecraft`.

- `scid`: integer or null. `norad_id`, `plane` and `slot` are integers or null, read from
  spacecraft metadata (`norad_id`, `plane`, `slot`) until domain makes them first-class.
- `profile`: null when unbound. `profile.version` is the version the spacecraft is pinned to.
  `profile.name` may be null if the profile was deleted.
- `routing_rule_count`: active, enabled routing rules for this spacecraft. Under DECISIONS #3 this
  becomes the materialized count from the profile's rules.
- `ready`: has a SCID, a profile, and `routing_rule_count > 0`.
- `last_received_at`: newest telemetry or limit evaluation received, or null if never heard
  ("Awaiting first AOS"). It is the same source as `/fleet`. It replaces the requested
  `first_heard_at`, which needs a projection that doesn't exist yet.
- `telemetry` (top level, on the list and on spacecraft detail): `"ok"`, or `"degraded"` when the
  durable telemetry history didn't answer in time (3 s). Then `last_received_at` comes from live
  values only and is `null` for spacecraft not heard since the last server restart: say "last
  received may be incomplete" rather than "never heard".
- **Not in v1:** `configuration` (`active_version`, `draft_status`) from the requested shape. The
  configuration draft and activation model is being reworked into mission change sets
  (DECISIONS #1), so this field arrives with that seam instead of shipping a shape that is about
  to change.

Errors: `404 mission_not_found`.

## `GET /api/v1/missions/:mission_id/profiles`

Active spacecraft profiles, each at its latest version, sorted by name. Refetch on `invalidate`
with `spacecraft`.

```json
{"data": {"profiles": [
  {"id": "profile-…", "name": "Earendil Block 1", "version": 4,
   "downlink_protocol": {"value": "tm", "label": "CCSDS TM"},
   "uplink_protocol": {"value": "tc", "label": "CCSDS TC"},
   "packet_protocol": {"value": "space_packet", "label": "CCSDS Space Packet"},
   "catalog_revision": {"id": "catalog_revision_…", "number": 4, "label": "rev 4"},
   "spacecraft_count": 500, "spacecraft_on_older_versions": 3, "override_count": 12,
   "last_change": {"version": 4, "revision": null, "at": "2026-11-12T10:00:00Z", "actor": null}}
]}}
```

- `spacecraft_count`: spacecraft pinned to any version of this profile. `spacecraft_on_older_versions`
  is the subset pinned below `version`.
- `catalog_revision`: the catalog the profile's latest version sets (`SpacecraftType.catalog_revision_id`),
  `{id, number, label}` with `label` "rev N" ("rN" is a change-set revision), or `null` when the
  profile sets none. `number`/`label` are `null` if the revision can't be found.
- `composition` (D2, #543): the composition behind this revision (shape in setup.md's
  'Compositions' section), or null.
- `override_count`: per-spacecraft override entries (spacecraft × path) across the spacecraft
  pinned to the profile, as the detail's `override_count`. `last_change`: the detail's
  `profile.last_change` (`{version, revision: null, at, actor: null}`: when the latest version was
  made), or `null` if its history row is missing.

## `GET /api/v1/missions/:mission_id/spacecraft/names`

Spacecraft id → name and SCID, for a screen that names the craft its own rows carry (Plan,
Re-plan) without the fleet read's telemetry and limits (#847). Members of the mission. Both forms
answer `{data: {names: [{id, name, scid}]}, meta: {next_cursor}}`; `scid` is null for a craft that
has none yet. Archived spacecraft are included (plans still name them).

- **By ids**: `?ids=a,b,c`, at most 100 (the small sets a screen already knows). Unknown ids are
  left out. `next_cursor` is null. More than 100 is `422 invalid_params` (`details.ids`).
- **By SCIDs** (R50a): `?scids=312,313`, at most 100, the same answer and bounds
  (`details.scids`; a value that is not a whole number is `422 invalid_params` too). A URL that
  holds a SCID names its spacecraft with this read.
- **Search** (R50a): `?q=text` is a page of the **active** spacecraft whose name contains the text
  (any case) or whose SCID starts with it, sorted by name then id (the rule of a dashboard's scope
  picker, `GET /dashboards/scope-spacecraft`). `limit` 1-50 (default 20; outside that falls back to
  20), `cursor` as below. `data.matched` is how many spacecraft match, not the page, so a picker can
  say "20 of 312". An empty `q` matches all. Archived spacecraft are found by `ids` and `scids`,
  not by search.
- **No `q`, `ids` or `scids`** is the search with an empty `q`: every active spacecraft, a page of
  20 (`limit` 1-50), with `data.matched`. There is no form that answers more than 100 names (R50a;
  it was a page of up to 500 with no count). A cursor the server didn't make is `422
  invalid_params` (`details.cursor`).

## `GET /api/v1/missions/:mission_id/spacecraft/:spacecraft_id`

Refetch on `invalidate` with `spacecraft`.

```json
{"data": {
  "spacecraft": {"id": "…", "name": "EARENDIL-312", "scid": 312, "norad_id": null,
                 "plane": 13, "slot": 12, "last_received_at": null},
  "profile": {"id": "profile-…", "name": "Earendil Block 1", "version": 3, "latest_version": 4},
  "managed_source_endpoint": {"id": "spacecraft_runtime:spacecraft-…", "exists": true,
                              "source_ref": "EARENDIL-312"},
  "configuration": null,
  "routing_rules": [
    {"id": "…", "name": "Primary downlink", "purpose": "TM", "direction": "inbound",
     "role": "primary", "enabled": true, "active": true,
     "transport": {"id": "…", "name": "Svalbard X-band"}}
  ],
  "readiness": {"ready": false, "checks": [
    {"key": "identity", "status": "ready", "title": "SCID 312", "body": "The spacecraft has a SCID."},
    {"key": "profile", "status": "caution", "title": "Earendil Block 1 v3", "body": "Pinned to v3; the latest is v4."},
    {"key": "routing", "status": "ready", "title": "6 routing rules", "body": "Active, enabled rules cover it."},
    {"key": "telemetry", "status": "not_set_up", "title": "Never heard", "body": "No telemetry has been received yet."}
  ]}
}}
```

- `profile`: null when unbound. `name` and `latest_version` are null if the pinned profile was
  deleted (the `profile` check is then a `blocker`).
- `managed_source_endpoint` (#1201): the spacecraft's managed source endpoint, the one its routes
  deliver to and decode binds. `source_ref` is the provider's name for the spacecraft, which
  scheduling sends; `null` means bookings are refused with `missing_provider_spacecraft_reference`.
  Set it through the reviewed change set, `{kind: "source_endpoint", action: "update",
  entity_id: id, changes: [{path: "source_ref", value}]}`. Preview (NO-GO) and apply refuse a
  duplicate as a validation error on `source_ref`:
  - `{"path": "source_ref", "code": "source_ref_taken", "message": "Another source endpoint of this
    spacecraft already uses this provider reference."}` when another endpoint of the same
    spacecraft holds it;
  - `{"path": "source_ref", "code": "source_ref_used_by_spacecraft", "message": "<Name> already
    uses this provider name.", "details": {"spacecraft_id": "…", "spacecraft_name": "…"}}` when
    another spacecraft's managed endpoint holds it. A provider identifies a spacecraft by this
    name, so it is unique across the mission's managed endpoints. `exists: false` until a
  route or the telemetry app creates the endpoint; nothing can be set before then.
- `routing_rules[].transport` has no `version`: a route names its transport and the current
  version resolves at apply (DECISIONS, routing drop (a), 11-16; the field was removed).
- `routing_rules[].direction`: `inbound | outbound | bidirectional`. These are the model's values
  (inbound = downlink, outbound = uplink), not the `downlink | uplink | both` that was requested.
  `role`: `primary | candidate | contributing`. Archived rules appear with `active: false`, active
  ones first.
- `routing_rules[].origin` (ux U79): `profile | spacecraft` (a future value: decode as
  unrecognized, no tag). `route_id`: the extra route's id (the `spacecraft_route` entity) when
  `origin` is `spacecraft`, else `null`; an extra route's two legs are two rows with the same
  `route_id`. `station`: `{id, code, name}` (code and name `null` when the station is gone), or
  `null` when the rule has none. Edit and Remove key on `route_id`; Remove stages
  `{kind: "spacecraft_route", action: "delete", entity_id: route_id}`.
- `GET …/spacecraft/:spacecraft_id/routes/:route_id` → `{id, document}`: the extra route as staged,
  for the editor (an empty transport stays empty, a name template stays a template). `404
  spacecraft_route_not_found` when it isn't an extra route of that spacecraft.
- `readiness.checks[].status`: `ready | blocker | caution | not_set_up`. `ready` is true when
  `identity`, `profile` and `routing` are not blockers (`telemetry` is informational), the same rule
  as the directory's `ready`.
- `configuration`: `null` in v1, for the same reason as the directory (DECISIONS #1 change sets).
- `commanding_enabled`, `telemetry_enabled` (top level, §11 L17): what the active configuration
  does now, `true | false`, or `null` when the mission has no active configuration for it. Show
  these as the switches' current values in the edit form.

Errors: `404 mission_not_found`, `404 spacecraft_not_found`.

## Spacecraft edits (§11 L17, L22): the `spacecraft` change-set kind

Staged through change sets (changes.md) with `kind: "spacecraft"`. The form comes from
`GET …/config/kinds/spacecraft/schema`: `display_name`, `scid` (0–1023), `spacecraft_type_id`
(enum of the mission's shared profiles, by name), `spacecraft_type_version` (section
`identity`), then `commanding_enabled` and `telemetry_enabled` (booleans, section `switches`, with
ux's U40 help).

- **Create**: `{kind: "spacecraft", action: "create", document: {display_name, scid?,
  spacecraft_type_id?, spacecraft_type_version?, commanding_enabled?, telemetry_enabled?}}`.
- **Update**: `{kind, action: "update", entity_id, changes: [{path, value}]}`. **Unchanged means
  absent**: send only the paths that change. An explicit `null` for a switch is `422
  invalid_params` with `details["ops.<i>.changes.<switch>"]` (create:
  `details["ops.<i>.document.<switch>"]`), on both preview and stage.
- **Profile without a version** means that profile's latest version: the server fills
  `spacecraft_type_version` before validating. A version without a profile stays `422` ("Choose a
  profile and its version together"). To keep the current pin, leave both out. Sending
  `spacecraft_type_id` alone re-pins to the latest even if it's the current profile.
- **An unchanged pin passes** even when that profile version is no longer active (the domain's
  `same_pin?`). The form shows the current value as `<name> (inactive)` from this detail read's
  `profile`.
- **Archive** is `action: "delete"` on the wire. The console says "Archive". It leaves the
  mission's lists, fleet and planning when applied; its id, SCID and history stay.

HOLDs on the preview's `compatibility` check (`items[]`: `{kind: "spacecraft", entity_id,
reason, blocking, sentence, details?}`; sentences are ux's U40):

| reason | blocking | when | details |
|---|---|---|---|
| `spacecraft_commands_waiting` | **yes** | archiving one with command requests still waiting to release | `{waiting_requests, booked_passes, earliest_pass_at}` |
| `spacecraft_passes_booked` | no (acknowledge) | archiving one with passes still booked to start later | same |
| `spacecraft_has_traffic` | no (acknowledge) | archiving one that has ever had passes booked or commands requested | none |
| `commanding_disabled_cancels_commands` | no | turning commanding off with commands waiting | `requests` |
| `commanding_command_in_flight` | **yes** | turning commanding off while one is being sent | `requests` |
| `telemetry_disabled` | no | turning telemetry off | none |
| `telemetry_packet_inputs_required` | **yes** | turning telemetry on without handled APIDs | none |
| `telemetry_app_not_installed` | **yes** | turning telemetry on for spacecraft without the telemetry app (ux U63; domain e587668da) | `{app_key, app_name}` (`app_name` null without a registry display name); ONE item for all such spacecraft: `entity_id` the first, `spacecraft_ids` all. The console titles it "Telemetry app not installed" and links "Open Setup › Apps" to `/setup/apps/<app_key>` |
| `scid_shared_in_organization` | no (acknowledge) | a spacecraft create, or an update changing its SCID, when another mission in the same organization has a non-archived spacecraft with that SCID and the two missions' non-archived providers share a provider account (ux U81 §1; never across organizations). One item per other mission the viewer can open, plus at most one folded item for the rest | `{scid, provider_accounts: [{id, name}], mission: {id, name} \| null, mission_count}`: all four keys always; `provider_accounts` ≥ 1, sorted by name, `name` nullable (the union on the folded item); `mission` null on the folded item; `mission_count` 1 when named, ≥ 1 when folded |

`earliest_pass_at` is ISO 8601 UTC or null. The sentences already carry the counts and the §4
short time. A blocking item can't be acknowledged away: submit answers `409 holds_blocking`,
and so does approve if one appeared after the submit; checks that can't run answer
`503 preview_failed` ([changes.md](changes.md) Errors, #262).
If an apply still meets one of the telemetry conditions (applied anyway, or a race after the
preview), it answers in words, never a generic failure (ux U63): `409 telemetry_app_not_installed`
or `409 telemetry_packet_inputs_required`, `details: {spacecraft_ids}`, `message` naming up to three
spacecraft in full, else "12 spacecraft" ("Not applied: the telemetry app isn't installed on
EARENDIL-312. Install the app in Setup › Apps first." / "Not applied: telemetry can't be turned on
for EARENDIL-312 until its packet inputs are set up.").

Defence in depth: a request whose spacecraft was archived anyway (queued between preview and
apply) is never sent. At release it's canceled with `end_reason: spacecraft_archived`
(commanding.md) and its lane moves on.

## The model approval gate (U65, DECISIONS #92 a)

A catalog import makes a mission-model revision; a generation can't introduce it until an
organization administrator approves it against a comparison report. The console names a model
by its catalog revision ("catalog rev 4"); the model revision id is Technical details. Base
`/api/v1/missions/:mission_id/mission-model-revisions`.

- `GET ?status=candidate|approved|rejected|retired` (default `candidate`) → `{revisions: [{id,
  status, imported_at, imported_by {id, name} | null, catalog_revision {id, number, label,
  database_id} | null, latest_comparison_status: passed|failed|null}]}`, newest first.
- `GET /:id` → `{id, status, imported_at, imported_by, catalog_revision, decision {kind:
  approved|rejected, by {id, name}, at, report_id | null, reason | null, retroactive} | null,
  viewer_can_decide, viewer_is_importer, cannot_decide_because: not_admin | not_approvable |
  self_approval | composer | authors_unknown | plans_not_ready | null, cannot_decide_details: {via_service:
  {id, name} | null} | {service: {id, name} | null} | null, cannot_approve_because: not_in_catalog | null,
  plans_ready, comparison: <cmp> | null}`. `imported_by`
  null reads "Importer not recorded". `imported_by` names a person only while they hold an
  active membership in the mission's organization, never by email (#366, #146's rule). A member
  with no display name is `{id, name: null}`. Anyone outside the organization is `{id: null,
  name: null}`: recorded, but not named, and their id isn't sent. `cannot_approve_because` (11-17, ux U88) is
  `not_in_catalog` when the approve check refuses it as not catalog-named (a second run of a file
  makes one). Since D2 (#543) it's that check itself (E1: a composition names the revision and
  each of its layers came from an import a catalog revision names), so a composed revision, which
  has no catalog revision of its own, isn't flagged: Approve is refused (`409 mission_model_revision_not_in_catalog`), Reject stays;
  `cannot_decide_because` wins when both are set. `self_approval` and `authors_unknown` (#280) come
  from the same check the approve path makes; `cannot_decide_details` carries the approve refusal's
  details for them (null otherwise). Importers (11-17) are the people recorded on the catalog
  revisions naming the model revision plus the people who ran a completed import run that made
  it (every run makes its own model revision, so a reimport's has only its runner);
  `imported_by` is the first. A service or Cadence's own seed never counts as one.
- **On `GET /:id` only** (#195, ux U102; additive, read as optional), `catalog_revision` also has:
  `import_run_id` (the run that made that catalog revision; always present and never null when
  `catalog_revision` is: both come from one row), `breaking: integer | null` and
  `breaking_base: {catalog_revision_id, revision} | null`.
  - The base is the revision before it in the same catalog database: the highest `revision_number`
    below its own. It's the same function as C3's `base_revision`, so `breaking` always equals the
    `diff.summary.breaking` that the import page showed for `import_run_id`. Catalog revisions are
    always numbered (`revision` is never null), immutable and never deleted, so a revision's base
    and count don't change when later revisions are imported. Only a release that changes what
    counts as breaking (C3's rules below) can change the count. It's computed per read, not stored.
  - `breaking_base` null: the database's first revision, with nothing earlier to compare
    (`breaking` null). `breaking_base` set with `breaking` null: the diff couldn't be read, as C3's
    `diff` below (no model, a model revision not stored for this mission, or a failed query; #367).
    Both set: the count. `0` means nothing breaks; an unknown count is never sent as `0`.
  - The list (`GET ?status=`) doesn't carry these fields (one diff per row would read every model).
- **Compositions (D2, #543; design `docs/apogee/domain/mission-composition-design.md` §6;
  additive, read as optional).** The list rows and `GET /:id` carry `composition`, the shared
  object below, or null when no composition names the revision. `GET /:id` also carries:
  - `importers: [{layer_id, importers: [<actor>], importers_count}]`: per imported layer, in mount
    order, the people and services the approve check counts as that layer's importers (at most
    100 named, in no promised order; `importers_count` is exact). The composer is
    `composition.created_by`, not repeated here. Empty when no composition names the revision.
  - `breaking_base: {revision_id, composition: {composition_id, number | null} | null,
    catalog_revision: {id, number} | null} | null`: exactly the revision approval compares
    against (`ModelApprovalGate.default_baseline/3`: the previous import of the same lineage, else
    the revision most craft run), so U102's line can say "compared with rev 3" or "compared with
    composition 2". Null when nothing earlier exists. `catalog_revision.breaking_base` above stays
    as it is.
  - `cannot_decide_because` adds `composer`: the viewer is refused only because they (or a service
    they're accountable for) made the composition, and they import none of its layers. If they're
    an importer too, it stays `self_approval`. `cannot_decide_details` for `composer` is
    `{via_service: {id, name} | null}`, as for `self_approval`.

  **The `composition` object**, shared by every read that shows one (profiles, overrides,
  spacecraft configuration, activation rows and this one):

  ```
  {composition_id, number: integer | null, imported_layers: [{layer_id, mount, catalog_revision:
   {id, number, database: {id, name | null}} | null}], created_by: <actor> | null, created_at}
  ```

  - `number`: the mission's short number for the composition ("Composition 3"), per mission,
    assigned in order of creation and never reused. Null only if a composition has none.
  - `imported_layers`: never empty, in mount order. Before D4 every composition has one layer at
    `/`. A layer's `catalog_revision` is the earliest catalog revision in the mission that imported
    it (by creation, then id; derived, not stored), which may be in another database than the
    one a profile names. Null only if no catalog revision did.
  - `<actor>` is `{kind: user | service | system, id, name, run_by: {id, name} | null}`. A person
    has `id` and `name` only while an active member of the mission's organization (a member
    without a display name: `name` null); anyone else `id: null, name: null`. A service of the
    organization: its id and name; another organization's: nulls. A system actor (a seed or a
    script): its system id, `name` null (say "Cadence"), and `run_by` naming who ran it by the
    same member rule (#513, as `requested_by`). Never an email.
  - `created_by` is null only for the compositions the D1 migration made for existing catalog
    revisions (nobody chose them).
  - Until pins exist (D3), a read's composition is the one its model revision belongs to (that
    revision's link), so every read shows the same composition for the same revision.
- `POST /:id/comparison {}` → `201 <cmp>`, synchronous, against the mission's active binding set
  and the revision this one replaces (the previous catalog revision's model in the same
  database, else none). Reports dedupe on content.
- `<cmp>` = `{report_id, passed, against {revision_id, catalog_revision_number} | null, replay
  {status: not_required|not_run|passed|failed, reason: qualification_corpus_required | null,
  cases, failed_cases [{name, reason}]}, risk: low|medium|high, totals {added, removed, changed},
  sections [{kind, added, removed, changed}], affected_kinds [kind], changed_targets [target],
  generated_at}`. `kind` and `target` are known vocabularies (read as known text). `not_run` is
  "Replay: not run…" (a caution, never shown as passed); `not_required` is "Replay: not needed for
  a low-risk change."
- `POST /:id/approve {comparison_report_id}` and `POST /:id/reject {reason}` (reason required;
  only a candidate) → `200` the read. Refusals, worded per ux U65: `403 forbidden` (not an org
  admin), `403 human_mission_model_approver_required`, `403 mission_model_self_approval_forbidden`
  (the importer, under 'independent'; `details: {via_service: {id, name} | null}`, #280: a service
  identity you're accountable for imported it), `403 mission_model_approver_authors_unknown`
  (`details: {service: {id, name} | null}`, #280: a service identity with nobody recorded as
  accountable imported it, so nobody can approve it yet), `409 mission_model_comparison_not_passed`, `409
  mission_model_comparison_mismatch` (another revision's report: run it again), `409
  mission_model_runtime_plans_not_ready`, `409 mission_model_revision_not_approvable`, `404
  mission_model_revision_not_found` / `mission_model_comparison_report_not_found`, `422
  mission_model_decision_reason_required` ("Give a reason first."), `422
  mission_model_decision_reason_too_long` (over 2,000 bytes), `422 invalid_params`.
- Approve takes an optional `operation_id` (#260; 1-120 characters, else `422 invalid_params`),
  recorded with the approval. Its `200` carries `replayed: false`. On an **already approved**
  revision approve records nothing (the first approver stays), in this order: the separation
  check still applies (the importer gets `403 mission_model_self_approval_forbidden` or
  `…_authors_unknown`); the same `operation_id`, approver and `comparison_report_id` as the
  recorded approval answer `200` (the read) with `replayed: true`; anything else answers `409
  mission_model_revision_already_approved`, `details: {decided_by: {id, name} | null,
  decided_at | null}`, both set or both null. `decided_by` names an active member (C1: a person
  no longer a member reads `{id: null, name: null}`; never a stored name or an email). Before
  #260 this answered `200` with the revision unchanged (breaking).
- `POST /:id/withdraw {reason, operation_id?}` (E2, #546; U109 "Withdrawing an approval") →
  `200` the read, with `status: "withdrawn"` and `decision: {kind: "withdrawn", by, at,
  report_id: null, reason}`, plus `replayed`.
  - Only an approved revision, and only an org admin with the authority to approve. No four-eyes:
    withdrawing narrows what can run and stops nothing.
  - `withdrawn` is final: approve refuses it, and running that model again takes a new revision.
  - The decision is an append-only `mission_model_decisions` record.
  - Every read carries `viewer_can_withdraw` (an approved revision and a viewer who may approve).
  - Refusals: `422 mission_model_decision_reason_required` / `…_too_long`, `403 forbidden`, `409
    mission_model_revision_not_withdrawable` (not approved, or already withdrawn by another
    operation). A service identity's bearer is refused `403 service_not_allowed` before it reaches
    the action.
  - **`affected_groups`** (the CTO's addition, #546): on the withdraw answer and on a withdrawn
    revision's read, the GO'd command groups still waiting to release on a craft that runs this
    revision, so the person withdrawing can ask for an abort right away. The shape is
    `[{group_id, name, state, go_at, spacecraft: [{id, name, scid}], spacecraft_count}]`:
    - at most 50 groups, newest GO first, with `affected_groups_count` giving the total;
    - `state` comes from the command group states (today always `queued`);
    - `spacecraft` holds at most 5 of the group's affected craft by name, and `spacecraft_count`
      counts them all;
    - both fields are `null` on a revision that isn't withdrawn.
    
    The rest past 50 are at `GET /api/v1/missions/:mission_id/command-groups?withdrawn_revision=<id>&state=queued&stage=queued_for_contact`. A
    group's page (`…/command-groups/:id`) names all its craft.
  - The same `operation_id` by the same person replays `200` with `replayed: true`.
  - After a withdrawal:
    - staging a pin to that composition is a validation NO-GO with `details.reason: "withdrawn"`
      and `details.decision {revision_id, kind, by: {id, name}, at, reason}`, unless an older
      approved, runnable revision of the same composition is left, which staging then selects
      and records;
    - an in-flight set's apply refuses `409 restage_needed` with `current_reason: "withdrawn"`
      and the same `decision`.
- The catalog read's revision rows (`GET /catalog?database_id=`) carry `model {revision_id,
  status} | null` for the row tag (NEEDS APPROVAL / APPROVED / REJECTED).
  - `composition_id` (D2, #543): the id of the composition behind the row's model revision, or
    null.
  - `current_revision.composition_id` (#748, for #752): the same for the current revision, so a
    client can pin it (D3) without listing the revisions.
- Preview HOLD `mission_model_not_approved` (blocking; compatibility check): `details
  {catalog_revision_id, catalog_revision_number, catalog_database_id, mission_model_revision_id}`.
- Apply refusals: `409 mission_model_revision_not_approved {mission_model_revision_ids,
  catalog_revision_numbers}` ("Not applied: catalog rev 4 isn't approved yet.") and `409
  mission_model_comparison_failed {mission_model_revision_id, comparison_report_id,
  catalog_revision_number}` ("Not applied: catalog rev 4's comparison didn't pass.").
- Audit (kind `config`, target `{kind: mission_model_revision, id, label: "catalog rev 4"}`):
  "Approved catalog rev 4 (comparison passed against rev 3; replay not run)" / "Rejected catalog
  rev 4" with the reason. An approval of a revision some spacecraft already run (grandfathered;
  domain 71ce7d850) is retroactive: `decision.retroactive: true`, and the audit line reads
  "(retroactive; comparison passed against rev 3; replay not run)".

## Spacecraft configuration workspace ((B), owner: api)

A spacecraft's configuration in the console (director 11-17; ux U94): the host's workspace, over
the same read model, Drafts and `Fleet.SpacecraftConfiguration`. Base:
`/api/v1/missions/:mission_id/spacecraft/:spacecraft_id/configuration/workspace`.
Approve and reject stay on L10 (activation requests of kind `spacecraft_configuration`).

**DECISIONS #109.** Change sets are the only writer of a spacecraft's Telemetry and Commanding
switches. The editable `document` never carries them; they're read-only in `switches`.

### `GET …/workspace?section=overview|catalog|communications|changes`

`{data: snapshot}`. `section` defaults to `overview`; anything else is `422 invalid_params
{section}`.

- `spacecraft_id`, `name`, `scid` (nullable), `section`.
- `token`: opaque; send it back on save and submit.
- `saved_version`: per craft (1, 2…); null when never saved (the document is derived).
- `document`: `{catalog_revision_id|null, handled_apids: [int], protocol: {downlink, uplink,
  frame_size, secondary_header_length, insert_zone_length, ocf_length, truncated_primary_header} |
  null}`. No switch keys, and no packet source: a craft's telemetry is read from its managed
  source endpoint, where routed downlink lands (#1191).
- `composition` (D2, #543), beside `document`: the composition behind the document's
  `catalog_revision_id` (shape in setup.md's 'Compositions' section), or null.
- `systems` (ADR-020 P5, #1078 B1), beside `document`: the SpaceSystems the saved `handled_apids`
  amount to in the document catalog's model, `[{system_id, path, name, bound: "all"|"some",
  apids: [int]}]` by path (`bound: "all"` when every container of the system is selected); `[]`
  when no APID is selected (a document whose `handled_apids` is absent reads as every APID: every system that has a container, `bound: "all"`); null when the document has no catalog or it has no compiled model. It is read from the catalog's telemetry plan alone (one row).
  Read-only: until B2 the input is still `handled_apids`.
- `external_changes`: bool.
- `switches`: `{telemetry_enabled: SWITCH, commanding_enabled: SWITCH}`, where SWITCH is `{value:
  bool, set: bool, revision: int|null}`. `set` false means no change set has set it (the value
  reads false). `revision` is the change-set revision that last set it; it's null until it's
  stored (null reads "set through Setup, Changes").
- `active`: `{version, generation, document}` (the same document shape), or null when nothing runs
  for the craft.
  - `active.composition` (D2, #543): the composition behind the active document's catalog
    revision (shape in setup.md's 'Compositions' section), or null.
  - `active.systems` (P5): as `systems`, for the active document.
- `review`: `{id, state: approval_pending|approved|rejected|withdrawn|superseded|stale|active,
  requester_id, version|null}` or null. From the dev reset (DECISIONS #112) it also carries the
  decision record's `subject`, `separated_from`, `admin_mode` and `applied_by`. Read them as
  optional until then.
- `approval`: `{requirement: direct|independent, policy_token, source:
  organization|inherited|overridden|enforced, can_request, can_review, can_save}`. Send
  `policy_token` back on submit. `can_save` (#595) gates editing: it's the draft save's own check
  (any mission operator), while `can_request` gates Request activation.
- `profile` (#595): `{id, name}` of the craft's own profile (spacecraft type), for U94's Open
  profile, or null when it has none.
- `catalog_set_by` (#595b): `profile | spacecraft`. It's `profile` when the craft's profile (with
  its overrides) names a catalog revision: that one is the catalog, and a draft naming another is
  refused with `spacecraft_catalog_set_by_profile` (DECISIONS #65). Otherwise `spacecraft`: the
  craft's own configuration sets it.
- `catalogs` (≤100): `{id, name, label, number, approval_status, declarations, packets, commands}`,
  where `number` is the catalog revision number (U65's "catalog rev 14") and `approval_status`
  (#595b) is its mission-model revision's gate state: `candidate | approved | rejected | retired |
  withdrawn`.
  (`withdrawn` isn't a model revision state; a withdrawn approval is E2's, #546.)
- `fleet` (≤100, this craft first): `{id, name, scid, active_catalog_id, has_changes}`, plus
  `fleet_total`.
- `presets`: `{id, version, name, protocol}` (profiles' framing).

### `PUT …/workspace/draft` `{token, document}`

Saves a draft; the active configuration stays in use. Answers the fresh snapshot (a new token).
`?section=` works as on GET.

- A switch key anywhere in `document`: `422 invalid_params`, message "Not saved: Telemetry and
  Commanding are changed with a change set, not in a spacecraft's configuration.", with
  `details["document.telemetry_enabled"]` / `details["document.commanding_enabled"]`: "Change this
  with a change set, from the spacecraft's Operation panel." Nothing is saved. (Drafts.save also
  ignores switch input, as the domain's backstop.)
- A malformed document: `422 invalid_params {document}`.

### `POST …/workspace/submit` `{token, policy_token, intent: review|activate}`

- `review`: `{state: approval_pending, request_id}`. It lists on L10.
- `activate` (a direct mission): `{state: active, execution_id}`, or `{state: needs_review}` when it
  was approved but the application couldn't be confirmed.
- A bad `intent`, or a missing token: `422 invalid_params`.

### `POST /missions/:mission_id/configuration/reviews` `{spacecraft | all_saved, policy_token, intent}` (#734)

One review (or one direct activation) of any number of spacecraft: there is no cap, and the
review's evidence is stored by hash, not in the activation's metadata. It takes the same
`policy_token` and `intent: review|activate` as the per-spacecraft submit, and answers its shape plus
`spacecraft_count`: `{state: approval_pending, request_id, spacecraft_count}`, `{state: active,
execution_id, spacecraft_count}` or `{state: needs_review, spacecraft_count}`.

- `spacecraft: {spacecraft_id: token}`: exactly these, each with the token its workspace snapshot
  gave. A token that changed since is `409 spacecraft_configuration_changed`, and nothing is
  reviewed.
- `all_saved: true`: every spacecraft whose latest saved draft differs from its active
  configuration, each at its current token. Nothing differs: `422 nothing_to_review`.
- Both, neither, an empty map, a non-text token, or no `intent`/`policy_token`: `422 invalid_params`.
- The other refusals are the submit's (`activation_policy_changed`,
  `spacecraft_configuration_review_unavailable`, `mission_model_revision_not_approved`, …). Access
  is the same operate check, over the mission.

### `GET …/workspace/catalogs/:catalog_revision_id/packets`

`{data: {catalog_id, packets: [{apid, name, definitions}]}}` (≤2048). An unknown catalog
revision: `404 catalog_revision_not_found`.

### Errors (the console envelope; messages are ux's U94 words on these routes only)

The messages name the spacecraft and the catalog revision ("catalog rev 14"), never an id ("this
spacecraft" / "that catalog revision" when it can't be known). The host's page keeps its own copy.
Someone outside the mission's organization gets `404 mission_not_found` on every route (the
console's mission scope), so the mission's existence doesn't leak.

| Code | Status | When |
|---|---|---|
| `spacecraft_configuration_changed` | 409 | The token is stale (save) |
| `spacecraft_configuration_review_unavailable` | 409 | Submit before a save, or with external changes |
| `spacecraft_configuration_review_stale` | 409 | The active fleet configuration moved |
| `activation_policy_changed` | 409 | The policy changed since the snapshot |
| `spacecraft_switch_set_by_change_set` | 409 | (submit) A change set turned a switch on or off after the draft was saved; save again |
| `spacecraft_catalog_set_by_profile` | 409 | The catalog is the profile's (a change set sets it) |
| `nothing_to_review` | 422 | (`POST /configuration/reviews`, `all_saved`) every saved draft is already active |
| `spacecraft_catalog_required` | 422 | Submit with no catalog |
| `spacecraft_packet_inputs_required` | 422 | Telemetry on without a source and packets |
| `spacecraft_catalog_unavailable` | 422 | The catalog revision isn't this mission's |
| `spacecraft_source_limit_exceeded` | 422 | Too many sources |
| `mission_model_revision_not_approved` | 409 | The catalog's model isn't approved (U65). `details {mission_model_revision_ids, catalog_revision_numbers}`: one number per id, in the same order; an entry is `null` when that catalog revision has no number, so read it as "a catalog revision" (U65, #272) |
| `activation_self_approval_forbidden` | 403 | You requested it, so another person approves it (U94; the same code L10's approve sends since #275). `details {via_service}` on L10 |
| `forbidden` | 403 | No operate access |
| `spacecraft_not_found` | 404 | Also when the craft is removed between the access check and the read (#272) |

## `GET /api/v1/missions/:mission_id/readiness`

The shape is setup-shapes.md §R, with **singular** verdict keys (agreed with fe-setup). Refetch on
`invalidate` with `spacecraft`, `catalog`, `data_sources` or `settings`.

```json
{"data": {
  "evaluated_at": "2026-11-08T02:41:17Z",
  "verdict": {"blocker": 1, "caution": 0, "stale": 0, "not_set_up": 2, "optional": 0},
  "areas": [
    {"key": "fleet", "status": "blocker", "count": 500, "unit": "spacecraft",
     "secondary_count": 1, "secondary_unit": "profile", "detail": null},
    {"key": "catalog", "status": "ready", "count": 3, "unit": "revisions",
     "secondary_count": 1, "secondary_unit": "catalog", "detail": "Latest rev 3 · FSW 3.1.0"},
    {"key": "comms", "status": "ready", "count": 2, "unit": "transports", "secondary_count": 500, "secondary_unit": "routing rules", "detail": null},
    {"key": "stations", "status": "unknown", "count": 4, "unit": "stations", "secondary_count": null, "secondary_unit": null, "detail": "Station health isn't tracked yet."},
    {"key": "data_sources", "status": "unknown", "count": null, "unit": "sources", "secondary_count": null, "secondary_unit": null, "detail": "No data-source health has been reported yet."},
    {"key": "apps", "status": "not_set_up", "count": 0, "unit": "installed", "secondary_count": 1, "secondary_unit": "available", "detail": null}
  ],
  "findings": [
    {"id": "fleet.spacecraft_without_routing_rule", "severity": "blocker",
     "cause": "spacecraft_without_routing_rule", "title": "12 spacecraft have no routing rule",
     "body": "They can't be contacted until a rule covers them.", "affected_count": 12,
     "fix": {"kind": "comms", "id": null, "label": null}},
    {"id": "apps.app_not_installed:limits", "severity": "not_set_up",
     "cause": "app_not_installed:limits", "title": "Limits & Alarming not installed",
     "body": "Ground limit checks are off. Alarms come only from flight events.", "affected_count": 0,
     "fix": {"kind": "app", "id": "limits", "label": null}}
  ],
  "recent_changes": [{"at": "…", "kind": "change_set", "version_label": "r3", "summary": "Rename",
                      "actor": {"name": "Alice"}}]
}}
```

Rules (v1), by area:

| Area | Findings (cause → severity → fix) | Status notes |
| --- | --- | --- |
| fleet | `no_spacecraft` blocker → `spacecraft_new`; `spacecraft_missing_scid`, `spacecraft_without_profile` blocker → `spacecraft_list`; `spacecraft_without_routing_rule` blocker → `comms`; `spacecraft_on_older_profile_version` caution → `profile` (one profile) or `spacecraft_list` | |
| catalog | `no_catalog`, `catalog_without_revision` blocker → `catalog_import` | detail "rev N · used by M spacecraft", or "rev N" ("rN" is reserved for mission config revisions) |
| comms | `no_transports`, `spacecraft_without_downlink` blocker → `comms`; `spacecraft_with_multiple_uplinks`, `spacecraft_with_disabled_route` caution → `comms` | |
| stations | `no_ground_stations` not_set_up → `station` | `unknown` when stations exist, because station health isn't tracked (never ready by default) |
| data_sources | `data_source_unavailable` blocker, `data_source_degraded` caution → `data_source` (id when it is just one) | `unknown` when no health has been reported |
| planning (no tile) | `planning_not_set_up` not_set_up → `contact_planning` | from `/contact-plans/setup` |
| apps | `app_not_installed:limits` not_set_up; other missing optional apps → optional; fix `app` with the app key | optional findings never degrade an area; detail names the missing apps ("A and B aren't installed") |

- Units are singular when the count is 1.
- `affected_count` is 0 for findings that aren't about a set of items.
- Route findings count affected active spacecraft once per cause across materialized profile and
  extra routes. The multiple-uplinks finding counts distinct enabled primary routes with an
  outbound or bidirectional leg. One rule across several stations is a single uplink choice.
  The downlink
  blocker applies to spacecraft with an enabled route. Spacecraft without enabled routes use
  `spacecraft_without_routing_rule`. The disabled-route finding covers active disabled rows.
  Archived routes and profile routes excluded by an override are outside these counts.
- Findings are sorted by severity (blocker first), then area order.
- `recent_changes` (R2): the mission's last 5 configuration revisions, newest first:
  `[{at, kind: "change_set" | "rollback", version_label: "r3", summary,
  actor: {name} | null}]`. `[]` when nothing has been applied yet (show the panel empty, or omit
  it). `version_label` is the revision number; open `GET /config/revisions/:n` for the detail.
  It's `null` only if the revisions can't be read.
- `permissions` (#1160): `["catalog.import"] | []`, the header's Import catalog, from the check
  an import makes (`Catalog.Upload.authorize/2`, `:operate_mission`). Add spacecraft reads
  `config.stage` from `GET /config` instead.

## `GET /api/v1/missions/:mission_id/profiles/:profile_id`

Profile detail with **schema-driven sections** (`Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema`, profile-routing
§3), so the form is generated from the server. Refetch on `invalidate` with `spacecraft` or
`configuration`.

```json
{"data": {
  "profile": {"id": "…", "name": "Earendil Block 1", "version": 4, "catalog_revision": null,
              "protocols": {"downlink": {"value": "tm", "label": "CCSDS TM"},
                            "uplink": {"value": "tc", "label": "CCSDS TC"},
                            "packet": {"value": "space_packet", "label": "CCSDS Space Packet"}},
              "last_change": {"version": 4, "revision": null, "at": "2026-10-19T02:29:00Z", "actor": null}},
  "inherit_count": 500, "on_older_versions": 3, "override_count": 0,
  "sections": [
    {"key": "framing", "label": "Framing", "fields": [
      {"path": "frame_parameters.frame_size", "label": "TM frame length", "type": "integer",
       "unit": "bytes", "enum": null, "range": {"min": 1, "max": 65535}, "default": 1115,
       "overridable": true, "runtime_impact": "generation",
       "help": "TM and AOS frames are at most 2048 bytes; validated per protocol.",
       "value": 1115, "overridden_by": 0}
    ]},
    {"key": "catalog", "label": "Catalog", "fields": [{"path": "catalog_revision_id", "type": "reference", "value": null, "…": "…"}]}
  ],
  "applications": {"telemetry_decom": {}},
  "rules": [], "routing_model": "per_spacecraft",
  "versions": [{"version": 4, "created_at": "2026-10-19T02:29:00Z", "actor": null,
                "spacecraft_count": 497}]
}}
```

- Fields are exactly the model-backed ones from profile-routing §3: framing (TM/TC/packet
  protocol, frame length, secondary header, insert zone, OCF, FECF, truncated primary header) and catalog.
  `versions[].spacecraft_count` is how many spacecraft pin that version ("12 spacecraft on v5"). The
  field diffs per revision come from `GET /config/revisions?entity_kind=spacecraft_profile&entity_id=`.
  `type` is `integer | boolean | enum | string | reference`; `runtime_impact` is
  `generation | routes | none`. Enum options come as `[{value, label}]`.
- `rules` comes from domain's profile routing (DECISIONS #3, shapes in domain.md "P2 additions");
  the overrides are a page of their own, `GET .../profiles/:profile_id/overrides` below (R95: a
  profile can hold one per craft, so the detail sends only the counts). `routing_model` is `"profile"` when the profile has rules, else
  `"per_spacecraft"` (legacy per-spacecraft rules not yet lifted). `override_count` and each
  field's `overridden_by` count the spacecraft overriding that path.
  - `overrides[].composition` (D2, #543; on the overrides page): for a `catalog_revision_id` override, the composition
    behind the catalog revision it sets (shape in setup.md's 'Compositions' section); null for
    any other override or a revision without one.
- `extra_routes` (ux U79), beside `overrides`: one entry per extra route a spacecraft on this
  profile has of its own, `[{spacecraft: {id, name}, route_id, name, station: {id, code, name} |
  null, legs: [{direction: "downlink" | "uplink", role}]}]`, sorted by spacecraft name then route
  name. `legs` use the profile rules' words, not the detail's inbound/outbound.
- The catalog field's `enum` lists the mission's catalog revisions, newest first, as `[{value:
  <catalog revision id>, label: "r3 · demo_spacecraft.yaml"}]` (render a select), or `null` when
  the mission has none.
- `catalog_revision` is `{id, number, label: "rev N"}` (or `null`), as the profile list sends it
  (#246). `number` and `label` are `null` when the profile's catalog revision id names none of the
  mission's catalog revisions (the id has no foreign key: another mission's, or one left over after
  a reset); read it as an unnumbered catalog revision. The catalog field's `value` is the profile's
  `catalog_revision_id`. `versions[].actor` and `last_change.actor` are `null` because profile versions don't
  record an author (change-set revisions do; `last_change.revision` fills in when profile edits go
  through change sets).
- `profile.composition` (D2, #543): the composition behind this revision (shape in setup.md's
  'Compositions' section), or null.
- `applications`: the profile's app defaults as raw JSON. A typed app-config schema needs each
  app's declared contract; that's planned.

Errors: `404 profile_not_found`.

## `GET /api/v1/missions/:mission_id/profiles/:profile_id/overrides`

The overrides of the active spacecraft on the profile (R95, QA-2518), a page at a time by
spacecraft name, spacecraft id, then path. `?limit=` 1-200 (default 100), `?cursor=` the previous
`meta.next_cursor`, `?spacecraft_id=` only that spacecraft's. Refetch on `invalidate` with
`spacecraft` or `configuration`.

```json
{"data": {"overrides": [
   {"spacecraft": {"id": "…", "name": "EARENDIL-001"}, "section": "catalog",
    "path": "catalog_revision_id", "profile_value": "…", "spacecraft_value": "…",
    "composition": null, "reason": null, "since_revision": 3, "set_at": "…",
    "actor": null, "redundant": false}]},
 "meta": {"total": 500, "next_cursor": "…" }}
```

`total` is the whole count under the same filter. An unreadable cursor is `422 invalid_params`; a
profile that isn't the mission's is `404 profile_not_found`.

## `GET /api/v1/missions/:mission_id/catalog` (C1)

The shape is setup-shapes.md §C1. `?database_id=` selects a database (default: the first by name).
`database` is `null` when the mission has none. Refetch on `invalidate` with `catalog`.

- `revisions`: newest first, at most 50. `import_runs`: newest first, at most 20.
- `permissions` (#1160): `["catalog.import"] | []`, whether the caller may import. It comes from
  the check the upload and a reimport make (`Catalog.Upload.authorize/2`: any mission operator;
  the candidate revision still needs an organization admin's approval, `:approve_mission_model`).
  C3 and the source-file page send the same.
- `revisions[].declaration_count` comes from the producing import run. `current_revision`
  also has `command_count` and `telemetry_count` (commands and telemetry parameters in its
  declarations); they're `null` only when the revision's model can't be read. Revisions in the
  list carry `null` for both (counting every revision would read every model).
- `revisions[].spacecraft_count`: spacecraft whose latest saved configuration references the
  revision.
- `revisions[].artifact.size_bytes` is `null` in the index (sizes would mean loading every file).
  C3 has the real size. `format_label` is the importer's display name.
- `revisions[].actor`: the importer of record, `{kind, name} | null`, by the same rule as `requested_by` below (#366; it was `{name}` from the stored name or email). `null` when none was recorded.
- `import_runs[].status`: `running | succeeded | failed`. There is no separate `pending` state: a
  queued import is `running`. `file_name` is known for runs that produced a revision, otherwise
  `null`.
- `import_runs[].requested_by` (#146, ux U103; additive, read as optional): who started the run,
  `{kind: user | service | system, name: string | null, run_by: {name: string | null} | null} | null`
  (`run_by` additive, #513). Also on C3's run detail and the
  source-file page's runs. `null` when the run recorded no actor. Two batched name queries per
  table, whatever its length. The name follows mms-security's rule (11-19); the console's words
  decide what shows:
  - `user`: the person's current display name, only while they hold an active membership in the
    mission's organization, checked at read time. A person from another organization (a platform
    admin acting as support), someone who has since left, or a member without a display name reads
    `name: null`, and the kind stays `user`: the act is never shown as Cadence's. There's no
    fallback to email or id; neither is ever sent. The name stored on the run at import isn't used.
  - `service`: the service identity's display name, only when it belongs to the mission's
    organization; otherwise `null`.
  - `system`: Cadence itself (a seed or a task), with the stored system name, which is never a
    person. `run_by` (#513, ux): the person who ran it, `{name}`, named by the same rule as
    `user`. A runner's name that can't be read is `{name: null}`, never an id. `run_by` is null
    for a system run that recorded no runner (one from before #513) and for `user` and `service`.
    The console reads "by Cadence, run by Mira K.". The same object is the source-file page's
    `uploaded_by`, C1's `revisions[].actor`, and the REST `requested_by`/`uploaded_by`.
  - **One exception: the organization's own Audit (#470).** OK'd by ca-security on its five
    conditions, with ux and lead (11-20); ca-ux's #523 has the screen words.
    `Workspace.OrganizationAudit` (the organization's own Audit, behind `:read_organization`) names a
    *former* member of that organization by their current display name too: in membership rows
    ("Removed Mira K. from the organization") and as the actor of their own past acts, as
    `{kind: "user", id: null, name}`: a former member's id isn't sent; a current member keeps
    theirs. The conditions:
    1. this read only; every other read keeps the rule above;
    2. only people with a membership row in that organization, in any state. A platform admin,
       or anyone never a member, is `{kind: "user", id: null, name: null}`;
    3. the display name only, never the email or an id as a name; without one, "a member";
    4. recorded here;
    5. a person offboarding erases reads unnamed (#220).

    Every platform event (`kind: "platform"`) is a platform admin's act. A nameless actor there
    reads "the team that runs Cadence" in the console (ux, #523).

## `GET /api/v1/missions/:mission_id/catalog/imports/:import_run_id` (C3)

The shape is setup-shapes.md §C3, plus `declaration_count`.

- `file.size_bytes` is the uploaded artifact's byte size.
- `diagnostics[]`: `{severity: error|warning|info, code, message, path}`, where `path` is a
  " / "-joined XTCE path or `null`. A run can succeed with error diagnostics (unsupported items
  are skipped).
- `revision`: `{id, number, label, composition_id}` or `null`. `composition_id` (D3, #544) is the
  revision's one-layer composition: what C3's rollout pins on profiles and overrides (`null` only
  if the import made none).
- `base_revision`: the revision before this run's revision in the same database (the highest
  `revision_number` below its own), or `null` (first revision, or no revision produced). It's the
  same base as the revision read's `breaking_base` (the model approval gate above).
- `requested_by`: as the index's run row (C1 above).
- `permissions` (#1160): as C1's; Replace file starts a new import.
- `diff` (DECISIONS #9 v1, from the two revisions alone): `null` when there's no base or either
  revision can't be read: it has no model, its model revision isn't stored for this mission, or its
  declarations can't be queried (#367: a missing model is never read as an empty one, which would
  show every item added and 0 breaking). Otherwise `{summary: {commands: {before, after, added, changed,
  removed}, telemetry: {…}, unchanged, total_before, breaking}, changes: [{op, kind, name, change,
  breaking}], truncated}`.
  - `total_before` counts the base revision's commands plus telemetry parameters; `unchanged` is
    how many of those didn't change. `other` declarations aren't in either count. They're not
    `declaration_count`, which is the importer's figure for this run (what it read from the file).
  - Items are what operators know: a **command** (with its arguments, argument types, encoding
    and verifiers) or a **telemetry** parameter (with its type and calibrator). Declarations no
    command or parameter references or names (containers, units, monitoring policies) are
    `kind: "other"`. `name` is the qualified name (`/commands/SET_MODE`).
  - `change` describes the first change, for example `arguments/duration/type: size_in_bits 8 →
    16`, `verifiers/Accepted on board: added (+1 more)` or `units degC → V`. It's `null` for added
    and removed items.
  - **Breaking**: a command or parameter removed; a command whose argument, argument type or
    encoding changed; a parameter whose type changed. Additions, descriptions, verifiers,
    calibrators and units aren't breaking. `changes` lists breaking first, at most 500
    (`truncated: true` beyond that).
- Errors: `404 import_run_not_found`.
- Live: refetch on `invalidate` with `catalog`.

## `GET /api/v1/missions/:mission_id/catalog/revisions/:revision_id/rollout` (C3 "Roll out to")

What staging this catalog revision on each profile would move, so the options can show
server-computed effect counts.

```json
{"data": {
  "revision": {"id": "catalog_revision_…", "number": 4, "label": "rev 4"},
  "profiles": [{
    "id": "profile-…", "name": "Earendil Block 1",
    "current_revision": {"id": "…", "number": 3, "label": "rev 3"},
    "spacecraft_count": 500, "on_current_version": 1, "on_older_versions": 499,
    "override_pinned": 0, "already_on_revision": 1, "moves_default": 0, "moves_all": 499
  }],
  "unprofiled_count": 0
}}
```

- Spacecraft: every non-archived spacecraft pinned to the profile, at any version. Each counts in
  exactly one of three buckets, checked in this order:
  1. `override_pinned`: its override sets its own `catalog_revision_id`, so it keeps it either way.
  2. `already_on_revision`: its configured catalog (latest configuration) is this revision.
  3. Movable.
  `override_pinned + already_on_revision + moves_all = spacecraft_count`.
- `moves_default`: movable spacecraft on the profile's current version. A profile op with the
  default rollout moves only those.
- `moves_all`: movable spacecraft at any version. A profile op with `options: {"rollout":
  "all_versions"}` (domain, 2ef4ca79) re-pins every spacecraft on the profile. Override-pinned ones
  keep their catalog, so this is what it moves catalog-wise.
- `on_current_version + on_older_versions = spacecraft_count`.
- `current_revision`: the catalog the profile sets today (`null` if none). `unprofiled_count`:
  spacecraft with no profile; a profile op never moves them.
- Profiles: active ones, sorted by name. Spacecraft pinned to a deleted profile aren't counted.
- Errors: `404 catalog_revision_not_found`.
- Live: refetch on `invalidate` with `catalog` or `spacecraft`.

## `GET /api/v1/missions/:mission_id/catalog/revisions/:revision_id/spacecraft` (#678)

The spacecraft that use a catalog revision, paged by name then id. Members of the mission.

- Answers `{data: {spacecraft: [{id, name, scid, uses, configuration_version}]}, meta: {total,
  next_cursor}}`.
- `uses` is a closed vocabulary: a non-empty subset of `["saved", "active"]`, in that order.
  - `saved`: the craft's **latest** saved configuration names this revision.
  - `active`: its active generation runs it.
- `configuration_version` is the craft's latest saved configuration version, or `null` when it
  has none.
- `scid` is `null` for a craft without one, and `name` is the craft's display name.
- `total` counts every craft that uses the revision. `?limit=` is 1–500 (default 200); a limit
  outside that range falls back to 200.
- Pass the previous `meta.next_cursor` as `?cursor=` for the next page; it's `null` on the last
  page.
- A fixed number of queries for any fleet size.
- Errors: `404 catalog_revision_not_found`, and `422 invalid_params` (`details.cursor`) for a cursor
  the server didn't make.

## `GET /api/v1/missions/:mission_id/catalog/revisions/:revision_id/apids` (§11 L17)

The APIDs the revision defines, with their packets: the choices for `handled_apids`.

```json
{"data": {"revision_id": "catalog_revision_…", "available": true,
  "apids": [{"apid": 100, "packets": ["HK_FAST", "HK_SLOW"]}]}}
```

- Sorted by APID, packets by name. Read from the revision's executable telemetry plan, so it's
  exactly what decode can handle.
- `available: false` (with `apids: []`) when the revision has no telemetry plan yet. Say "not
  compiled yet", not "no APIDs".
- Errors: `404 catalog_revision_not_found`.

## `GET /api/v1/missions/:mission_id/catalog/revisions/:revision_id/systems` (ADR-020 P5, #1078)

The SpaceSystems of the revision's mission model and what each holds: the choices a spacecraft's
binding offers (B2 switches the input from `handled_apids` to these).

```json
{"data": {"revision_id": "catalog_revision_…", "available": true,
  "systems": [{"system_id": "semantic:space_system:…", "path": "/bus", "name": "bus",
    "parent_id": "semantic:space_system:…" | null,
    "packets": [{"packet_definition_id": "…", "name": "HK", "runtime_name": "/bus/HK", "apid": 10}],
    "commands": [{"command_id": "…", "name": "SET_MODE", "runtime_name": "/bus/SET_MODE"}],
    "algorithms": 0, "policies": 1}]}}
```

- By path; `parent_id` is null only for the root `/`. A system with nothing in it is listed.
- A system binds its descendants (B2). `runtime_name` is the system's path joined with the
  definition's name; the id a point or command takes is that without its leading `/` (B3).
- `available: false` (with `systems: []`) when the revision has no compiled model yet.
- Errors: `404 catalog_revision_not_found`.

## Source files (§11 L18: K1-K3)

Under `/api/v1/missions/:mission_id/catalog/artifacts/:artifact_id`.

- **K1** `GET` → `{artifact: {id, file_name, format_label, format_version, media_type, size_bytes,
  sha256, uploaded_at, uploaded_by {kind, name} | null, database {id, name}, download_url}, revisions:
  [{id, number, label, imported_at}] (made from this file), import_runs: [<the index's run row>]
  (newest first, 50), permissions: ["catalog.import"] | []}`. `404 artifact_not_found`. `uploaded_by` follows the same rule as `requested_by` (C1, #366).
- **K2** `POST /reimport` (empty body) → `202 {import_run: {id}}`: the importer runs again on the
  stored file and makes a new candidate revision. `409 import_running {import_run_id}` while a run
  on this file is still going, `403 forbidden`, `404 artifact_not_found`. todo(authz): any mission
  operator, like an upload.
- **K3** `GET /download` → the stored bytes as an attachment (`content-disposition` with the file
  name). It's a plain link: the session cookie is enough. `404 artifact_not_found`.
- `download_url` also appears on the catalog index's `revision.artifact` and on the import run's
  `file.artifact {id, download_url}` (null when the run's file is gone).

## `POST /api/v1/missions/:mission_id/catalog/imports` (C2, multipart)

Fields: `file` (at most 50 MiB), `database_id` (optional; when absent, `name` is required and creates
a database), `revision_label`, `revision_notes`. Send `x-csrf-token`. The format is detected from
the file name and extension (the browser's media type is only a hint).

- `202 {"data": {"import_run_id": "…"}}`. Then poll or refetch C3 on `invalidate` with `catalog`.
- `422 invalid_params` (details keyed by field: `name`, `revision_label`, `revision_notes`,
  `file`), `422 unsupported_format` (details `{accepted: [{key, label, extensions}]}`),
  `413 file_too_large`. A body over the server's multipart limit is also rejected with `413`
  (code `file_too_large`) before it reaches the controller.

## `GET /api/v1/missions/:mission_id/catalog/importers`

`{"data": {"importers": [{"key": "xtce_1_3", "label": "XTCE 1.3", "extensions": [".xtce", ".xml"]}],
"max_bytes": 52428800}}`: the accepted-format chips.

## Mission compositions (D4)

Contract for [#545](https://github.com/donovanrost/cadence/issues/545). The four reads below are
mission-scoped console API reads and require `config.stage`. List responses have
`meta: {total, next_cursor}`. Pass the opaque `next_cursor` as `cursor` with the same query
parameters to continue. `total` counts matching rows across all pages, and `next_cursor` is
`null` on the last page.

Without `config.stage`, each read returns `403 forbidden`. A malformed cursor or one issued
for different query parameters returns `422 invalid_cursor`.

### `GET /api/v1/missions/:mission_id/catalog/layers?q=&cursor=`

The imported catalogs available to compose. `q` searches by name. Each page carries
`data.layers` in name order, then by layer ID.

```text
{layer_id, name, catalog_revision: {id, number, database: {name}},
 suggested_mount: string | null, content_sha256}
```

The suggested mount is an optional starting value. The create op supplies the chosen mount.

### `GET /api/v1/missions/:mission_id/catalog/compositions?cursor=`

`data.compositions` holds up to 50 rows, newest first. The list includes each catalog's
one-layer composition, which can serve as the starting place for an edit.

```text
{composition_id, number, created_at, created_by: {kind, id, name | null},
 imported_layers: [{layer_id, mount, content_sha256,
                    catalog_revision: {id, number, database: {name}}}],
 effective_revision_id, approval: approved | pending | rejected | withdrawn}
```

`number` is the mission's composition number. `imported_layers` are ordered by mount, with
`/` first. `effective_revision_id` names the base effective revision with no authored head.
`approval` is the state of that revision. `created_by` follows the composition actor naming
rules described in [The model approval gate](#the-model-approval-gate-u65-decisions-92-a).

### `GET /api/v1/missions/:mission_id/catalog/compositions/:composition_id`

`data` is the same composition row as in the list. Use the base `effective_revision_id` to
open the existing model approval read. Approval and rollout use their existing endpoints.
An unknown composition ID or one belonging to another tenant returns `404 composition_not_found`.

### `GET /api/v1/missions/:mission_id/catalog/rekey?layer=&from=&to=&cursor=`

Pass the layer ID and both absolute mounts, using `/` for the top. The response carries
`data.identities`, up to 100 rows ordered by `from_name`. Each row is
`{kind, from_name, to_name}`. Both names are qualified. The closed `kind` set is
`parameter`, `container`, `command`, `algorithm`, `monitoring_policy`, `parameter_type`,
`command_type`, and `unit`.

A `layer` that is outside the mission's imported layers returns `404 layer_not_found`.
An invalid `from` or `to` mount returns a `422` field error on that parameter,
using the create op's `mount_invalid` and `mount_too_deep` codes.

### Preview and stage a composition

`GET /api/v1/missions/:mission_id/config` includes the `config.compose` token in `permissions`
for holders of `:manage_mission`. A composition op requires both `config.stage` and
`config.compose`. For a caller with `config.stage` but without `config.compose`, preview and
stage return `403 config_compose_forbidden` before reading composition data or running any
checks. No operation in that request is staged.

Send the create op to `POST …/config/preview` in `{ops}` and to `POST …/config/stage` in
`{summary, ops}`, using the [change-set API](changes.md). The kind selects the `configuration`
lane. Compositions are immutable. A change to the catalog list or its mounts creates a new
composition.

```json
{
  "kind": "mission_model_composition",
  "action": "create",
  "document": {
    "imported_layers": [
      {"layer_id": "layer-bus", "mount": "/"},
      {"layer_id": "layer-payload", "mount": "/payload/eps"}
    ]
  }
}
```

Mounts on the wire are plain absolute paths. `/` leaves a catalog's names at the top. Every
other path has at most four segments. If the editor displays the place without a leading slash,
it adds the slash when sending a mount.

The composition check items in the preview carry a `reason` and `details`.

| Reason | Verdict | Details |
| --- | --- | --- |
| `mm_mount_collision` | `no_go` | `{layer, mount, against}`. `against` is one of the two shapes below. |
| `mm_rekey` | `hold` | `{layer, from, to, compositions_count, identities_count, identities}`. The first ten identity rows have the same shape and order as the re-key read. |
| `mm_compile_no_go` | `no_go` | `{code, layer: layer_id \| null}`, with the blocking compiler diagnostic's code. `layer` is `null` for a composition-wide diagnostic. |

A mount collision's `against` names the catalog directly.

- `{kind: "layer", layer_id, mount, catalog_revision: {id, number, database: {name}}}` for a
  conflicting mount.
- `{kind: "primary_name", name, layer_id, catalog_revision: {id, number, database: {name}}}`
  for a collision with a top-level name in the catalog at `/`.

Re-key checks use the mission's in-use compositions. These are the ones pinned by a profile or
spacecraft, including the one-layer composition of a catalog a spacecraft runs. For each
proposed layer, the server groups differing in-use mounts into one HOLD per `(layer, from, to)`.
`compositions_count` is the number of in-use compositions that mount the layer at `from`.
`identities_count` is the total number of changed names for that layer and mount pair.
Choosing a composition to start from only fills the editor. The same proposed document receives
the same check regardless of how it was assembled. Send the item's `layer`, `from` and `to`
to the re-key read for the full list. Submission requires `acknowledged_holds: true` and a
reason explaining the re-key.

The preview compiles the candidate's base effective revision in memory. Blocking diagnostics
produce `mm_compile_no_go` and prevent submission for review or apply. Apply compiles and
persists that same base revision. The operation's recorded stager becomes the composition
creator for model approval separation.

Shape, bounds and identity refusals are field errors on the op's `document`. Where present,
`index` is the zero-based position in `imported_layers`.

| Code | When | Details |
| --- | --- | --- |
| `composition_too_many_catalogs` | More than eight catalogs | `{max: 8}` |
| `composition_empty` | No catalogs | — |
| `mount_invalid` | The mount is not a plain absolute path. Empty segments, `.`, `..`, and characters outside `[A-Za-z0-9_-]` in a segment are invalid | `{index}` |
| `mount_too_deep` | More than four segments | `{index, max: 4}` |
| `primary_mount_taken` | A second catalog at `/` | `{index}` |
| `composition_layer_unknown` | The layer is not an imported layer of this mission | `{index}` |
| `composition_layer_repeated` | The same layer appears twice | `{index}` |
| `composition_exists` | The same content already has a composition | `{composition_id, number}` |

### Applied result

On a submit or review response with `data.state: "applied"`, `data.compositions` lists the
compositions created by the applied revision as `[{composition_id, number, effective_revision_id}]`.
Each `mission_model_composition` entry from `GET …/config/revisions/:n` carries the same three
fields in its `after`. Use those fields to link to the base revision's approval page from
Changes or History.

## Organization routes

Base: `/api/v1/organizations/:organization_id`. The organization comes from the URL, not
the session default. An actor who isn't an active member (or a platform admin in admin mode) gets
`404 organization_not_found`.

### `GET /missions` (pass-2 #11)

`{missions: [{id, slug, name, spacecraft_count, worst_state}]}`, sorted by name. `worst_state` is
the worst fleet state any of the mission's spacecraft is in (the fleet read's states, worst first:
`critical | caution | stale | nominal | never_heard`), or `null` when it has no spacecraft. Visible
to every member.

### Mission create (§11 L4; organization admins and platform admins)

Under `/organizations/:organization_id`, in the organization the path names:

- **M1** `GET /missions/slug?slug=` → `{slug, available, suggestion | null}`. A slug is unique within
  its organization; when it's taken, `suggestion` is a free variant (`earendil-2`).
- **M2** `POST /missions {name, slug}` → `201 {mission: {id, name, slug}}`. `name` 1–120
  characters; `slug` lowercase letters, numbers and hyphens, starting with a letter or digit, at
  most 64. Errors: `422 invalid_params` with **flat** field details, as AD1's (`{name: msg}`,
  `{slug: msg, suggestion}` for a clash, including one that loses a race); `403 forbidden` for
  anyone else (Policy `:create_missions`, todo(authz)). The new mission joins the session's
  missions on the next bootstrap. Creation isn't in the organization Audit yet (no store for it).

### Provider accounts (PA1, organization admins)

- `GET /provider-accounts` → `{accounts: [{id, name, provider: {key, label}, event_ingestion_mode, status: "connected" |
  "credential_revoked" | "not_checked", status_detail, expires_at: null, last_success_at, missions: [{id,
  name}], added_at, added_by: {name} | null}], adapters: [{key, label}], permissions:
  ["provider_accounts.manage"]}`.
  - `missions` lists the missions whose ground-network providers use the account.
  - `status` is `credential_revoked` when the account's credential is revoked (L13; older
    servers sent `auth_failed`), and `not_checked` before a first successful test.
  - There's no `expiring`: credentials carry no expiry yet.
- `GET /provider-accounts/:id/versions` → `{id, name, current_version, versions: [{version,
  created_at, actor: {kind: "user" | "system", id, name} | null, changes: [{field, label, before,
  after}]}]}`, newest first. `changes` compares with the version before (`[]` for version 1).
  Fields: endpoint, region, environment, client key, credential **reference** (never a secret),
  event ingestion and its settings, request policy, guardrails, provider settings. A rename
  changes the account's name without a new version, so it isn't listed. Errors: `404
  provider_account_not_found`, `403 forbidden`.
- `POST /provider-accounts/:id/test` → `{ok, checked: ["reference"], failed: null | "reference",
  reason, message}`. It checks the credential reference exists, isn't revoked and resolves in its
  secret backend. It doesn't call the provider itself yet, so `checked` says what was verified.
  `404 provider_account_not_found`.
- **Credentials are references, never secret values** (ux SettingsAuditProviders.md). Cadence
  stores a reference into the external secret manager (`backend: "external"`, `key` such as
  `providers/<org>/<account>`), or an environment-variable name (`backend: "env"`) where local
  provider credentials are enabled (development). Elsewhere `env` is refused with
  `details["credential.backend"]`.
- `GET /provider-adapters/:key/schema` → `{key, fields}`: kind-schema fields `base_url`,
  `environment_ref`, `region_ref`, `event_ingestion_mode` (enum `polling` | `disabled`, default
  `polling`), `credential.backend`, `credential.key`. There's no secret-value field. `404
  provider_adapter_not_found`.
- `POST /provider-accounts` `{provider_key, name, settings: {base_url, environment_ref, region_ref?,
  event_ingestion_mode?}, credential: {backend, key}}` → `201 {id, version: 1}`. It registers the
  reference without calling the provider; use Test afterwards.
- `settings.event_ingestion_mode` (qa L12/L13, 11-16): whether Cadence fetches the provider's
  contact events. `polling` | `webhook` | `hybrid` | `disabled`; omitted on create, `polling`. An
  account that is `disabled` (or `webhook`) is never polled. The console offers `polling` and
  `disabled` only (the schema's enum): webhook and hybrid need the provider set up to post to
  Cadence, which the console doesn't configure. Anything else: `422
  details["settings.event_ingestion_mode"]`, before anything is registered. The account row in
  `GET /provider-accounts` carries `event_ingestion_mode`.
- `PUT /provider-accounts/:id` `{name?, settings?, credential?}` → `201 {id, version}`. Settings and
  credential make a new account version (a sent `credential` registers a new reference). Sent
  settings **merge** onto the current version: `{settings: {event_ingestion_mode: "disabled"}}`
  alone changes only the mode. A rename alone writes no version (`version: null`); it's
  presentation, and it's audited. A blank name or one over 120 bytes: `422 details.name`.
- `DELETE /provider-accounts/:id` (optional `reason`) → `{id, state: "archived"}`. The account
  drops out of the list. While missions use it: `409 in_use` with `details.missions: [{id,
  name}]`. `409 already_retired`.
- Writes need `provider_accounts.manage` (organization admin). Errors: `422 invalid_params`
  (`provider_key`, `credential`, `settings`), `403 forbidden`.

### Provider-account grants and credential (L13, organization admins; owner: api-ops)

Under `/organizations/:organization_id/provider-accounts/:id`. Every route needs
`provider_accounts.manage`, else `403 forbidden`; an unknown account is `404
provider_account_not_found`. A stale view answers which thing changed, with its current version in
`details.version`, so the console can reload just that.

- `GET /` (PA2) → `{account: <PA1 row> + {version, credential: {ref, version: int | null, status:
  "active" | "revoked" | "missing"}, guardrails: {allowed_services: [..] | null, allowed_stations:
  [..] | null}}, grants: [<grant>], grantable_missions: [{id, name}], grantable_total: int,
  permissions}`.
  - `grantable_missions` are the missions with no active grant on the account, by name, at most
    50; `grantable_total` counts them all. The grant sheet offers these, never the listed grants
    subtracted from the org's missions (QA-13301).
  - `credential.status` is `missing` (and `version` `null`, only then) when no credential is
    registered under the account's reference (older accounts). There's nothing to revoke.
  - `credential.ref` is masked (`"…"` and the last 6 characters). The reference isn't a secret,
    but the console only needs to recognise it.
  - `grants` is every grant of the account (active and revoked; the latest version of each),
    newest first.
  - `<grant>`: `{id, version, mission: {id, name}, state: "active" | "revoked", allowed_services:
    [..] | null, allowed_stations: [..] | null, max_quota: int | null, reason: string | null,
    granted_by: {id, name} | null, granted_at, revoked_by: {id, name} | null, revoked_at | null,
    revoke_reason | null}`. A `null` restriction means the account's own guardrail applies.
    `mission.name` is always a string: a mission with no name on record reads as its id.
- `POST /grants` `{mission_id, allowed_services?, allowed_stations?, max_quota?, reason?,
  expected_account_version}` → `201 {grant}`.
  - The server rebuilds the credential reference and its version from the account version.
  - `409 account_changed {version}`, `409 account_archived`.
  - `422 invalid_params` with the field:
    - a restriction that widens the account's guardrails: `allowed_services`,
      `allowed_stations` or `max_quota`;
    - a malformed value;
    - `mission_id` (missing, or not this organization's);
    - `expected_account_version` missing.
- `POST /grants/:grant_id/revoke` `{reason, expected_grant_version}` → `200 {grant,
  flagged_reservations}`. `flagged_reservations` is how many open bookings that carry the grant
  now wait for an operator's review.
  - `422 invalid_params {reason: "Say why."}`; `422 invalid_params {expected_grant_version}`
    when it's missing.
  - `409 grant_changed {version}`, `409 grant_already_revoked`.
  - `404 account_grant_not_found` (also for another account's grant).
- `POST /credential/revoke` `{reason, expected_credential_version}` → `200 {account: <PA1 row>}`.
  - The row's `status` is `credential_revoked`.
  - The reason is recorded in the credential's audit entry.
  - Every mission provider on the account fails at credential resolve until the account points
    at a new reference.
  - `422 invalid_params {reason}`, or `{expected_credential_version}` when it's missing; `409
    credential_changed {version}`; `409 credential_already_revoked`.

### `GET /audit` (AU1, organization admins)

Query: `from`, `to` (ISO; default the last 7 days), `actor_id`, `mission_id`, `kinds` (comma
list of `config, commanding, access, alarms, contacts, data, provider_accounts, account,
platform`), `limit` (default 100; clamped to 1–200), and `cursor` (from `next_cursor`).
`mission_id` narrows the per-mission sources; organization-level events (organization settings,
access, provider accounts, account, platform) are always included.

`{events: [{id, at, actor: {kind, id, name} | null, kind, action, target: {kind, id, label} |
null, mission: {id, name} | null, reason}], sources: {included, missing}, built_at, next_cursor}`,
newest first.

- `built_at` (R88): when the server last built the log from its sources (UTC, or `null` until the
  organization's first build ends, with `events: []`). The read never builds: it returns the
  entries as built, and asks for a background build when they are older than 5 s (one in flight per
  organization). An audited write starts a build itself (R108c: a debounced trigger, about 300 ms
  after the write, at most 1 s while writes keep coming), so the entry shows within about a second
  and an open screen is told to refetch (`audit` on the `organization:<id>` channel, realtime.md).
  The 5 s bound stays as the backstop for a write that announced nothing. The console says "as of
  <built_at>"; a `null` is "being built", never an empty log.

- Who's named (#470): a current member of this organization by display name (`null` without
  one), with their id; a former member by display name with `id: null` (ca-security). This is
  C1's exception for this read (catalog C1 above), so "Removed Mira K. from the organization"
  names a former member. Anyone else, a
  platform admin included, is `{kind: "user", id: null, name: null}`. A service is named from its
  live row in this organization, else `{kind: "service", id: null, name: null}`. A name stored in
  a record is never used for a person or a service. Never an email.

- There's no single audit store yet, so this merges each domain's own records:
  - `config`: applied configuration revisions ("Applied r6 · 2 changes", "Rolled back to r4") and
    settings changes ("Changed Governance settings");
  - `commanding` (director 11-15, ux U59): a command group is ONE entry per decision, never one
    per member, target `{kind: "command_group", id: <command_group_id>, label: "SET_MODE and 2
    more for 12 spacecraft"}` (the console opens it at `ops.commands.request`, whose param is
    the group id): "Submitted <label>" (" · needs a second GO", " · 3 spacecraft have their own
    values"), or "Resent <label> (sent back at 13:02Z: “<original title>”)"; "Gave GO on
    <label>" (", excluding 2 spacecraft"), "Gave NO-GO on <label>", "Sent back <label>" (the
    note is the `reason`); "Aborted <label>: 40 uplinks canceled, 8 already sent" (the abort
    reason); "Released 2 uplinks of <label> into the SVL 14:05Z pass" (or "into a contact that
    wasn't a booked pass (SVL 14:05Z)", plus " · then stopped, 1 uplink still queued");
    "Acknowledged the Contact HOLD on <label>" (the note); "Canceled SET_MODE on EARENDIL-004 from
    <label>" (an operator canceling one member; the reason). Cadence's own cancels (expiry,
    fail-closed, a catalog change) fold to one entry per group and reason, actor `{kind:
    "service", id, name: "Cadence"}`, `reason: null`: "Canceled 12 uplinks of <label>: they
    expired before release" / ": what they were approved against changed" / ": the catalog
    changed" / ": EARENDIL-004 was archived" ("3 of its spacecraft were archived") / ":
    commanding was turned off for EARENDIL-004" ("for 3 of its spacecraft"), else
    "Canceled 12 uplinks of <label>." Notes and members' outcomes (failed, completed) aren't
    audit entries. Every command request belongs to a group, so a request has no entry of its own
    (R108c). The window is applied in SQL, so a 1,000-target group is a handful of rows;
  - `access`: invitations sent, accepted (by the new member) and revoked; members joining
    without an invitation; role changes and removals (by the admin who made them). Each carries
    its actor, so `actor_id` finds a person's own access events;
  - `alarms`: people acknowledging, assigning, handing off and annotating episodes (the note is
    the `reason`);
  - `contacts`: contact plan approval decisions ("Approved contact plan v1"; the 100 newest plans
    per mission), and planning policy changes ("Proposed planning policy v4" with the saver's
    `reason`, "Approved planning policy v4" / "Rejected …" with the decision's), target `{kind:
    "planning_policy", id, label: "Planning policy"}`;
  - `data`: data-source definition changes.
  - `provider_accounts`: account added, settings changed (a new version), renamed, retired;
    credential reference set / rotated / revoked; mission access granted / removed. Named by the
    account's current name (a rename says both names); the credential only as its reference.
  - `config` also carries dashboards created, archived and restored (dashboards.md §D3), target
    `{kind: "dashboard", id, label}`.
  - `account`: members changing their own password and signing out sessions (session.md
    §Account, Audit). The actor is the member; `target` is `null`.
- `sources.missing` is empty now. Keep handling it generically.
- Actions are server-made sentences.
- Settings entries: `{kind: "config", action: "Changed <Section> settings", target: {kind:
  "settings", id: <section key>, label}}`, with " (organization default)" and `mission: null` for
  the organization's own.
- An approval setting change (#233; ux U96) says which way it went, and adds `change: {before,
  after}` with raw values: on a mission `{approval_requirement, override: bool}` (the effective
  value, and whether the mission set its own); for the organization `{approval_requirement,
  allow_override}`. Sentences: "Loosened approval on EARENDIL: Needs a second person's approval →
  Applies without approval" / "Tightened approval on EARENDIL: …" (plus " (the organization's
  setting)" when the mission hands back to it); only the override changed: "EARENDIL now uses
  the organization's approval setting (…); what applies doesn't change." / "EARENDIL now sets its
  own approval setting (…); what applies doesn't change."; organization: "Loosened approval
  (organization default): …" / "Tightened …", and "Missions may now set their own approval
  setting." / "Missions can no longer set their own approval setting." (both in one save: two
  sentences, the value first). A change saved before #233 has no `change` and keeps "Changed
  Governance settings".
- **The missions an organization save moved (#430; additive).** An organization entry's `change`
  carries `missions: [{id, name | null, before, after}]`: every mission whose effective
  requirement that save changed (turning overrides off moves pinned missions to the default;
  turning them on applies the pins again; a default change moves the missions that inherit it),
  with raw values, in stored order. `name` is looked up under the entry's organization and is
  null for a mission that's gone (never its id). `[]` when none moved, and for saves before #430.
  The sentence adds one per new value, in the setting's own words, never "loosened"/"tightened"
  (ux): "Changed on 2 missions to Applies without approval: EARENDIL and KESTREL." / "Changed on
  1 mission to Needs a second person's approval: VEGA." Up to three names, then "and N more"; a
  null name reads "Unknown mission"; a value outside the two reads "Changed approval on N
  missions."; none moved, no sentence. Only organization admins read this log, so no
  mission-level reader sees other missions' names or settings. A settings change's actor is named from the stored
  id by this log's rule above (#470), never the stored name, which is an email in rows saved before
  #470; `actor_id` now finds a current member's settings changes too. The log holds
  each section's 10 most recent changes per scope, for the Governance, Commanding, Configuration
  and Pass review sections.
- The per-field settings migration shows as one entry per mission it rewrote: `actor: null`,
  `target: null`, action "Settings now follow the organization except the fields set for this
  mission." (plus " Approval settings stay set for this mission, even where they match the
  organization." when it kept approval fields equal to the organization's).
- `platform` events (platform admin actions on the organization) also carry `organization`.
- `403 forbidden` for non-admins; `422 invalid_params` (`kinds`, `from`/`to`, `limit`, `cursor`).

### `GET /people` (O1)

```json
{"data": {
  "members": [{"user_id": "user_…", "display_name": "Mira K.", "email": "mira@…",
               "role": "member", "capabilities": [],
               "joined_at": "2026-10-19T02:29:00Z"}],
  "invitations": [{"id": "…", "email": "ana@…", "role": "member", "invited_by": {"name": "Ada Admin"},
                   "sent_at": "…", "expires_at": "…", "status": "pending", "decided_at": null}],
  "permissions": ["org.invite", "org.manage_members"]
}}
```

- Visible to every member. `permissions` are the **caller's** org-level actions (empty for plain
  members), for gating the invite panel.
- `capabilities` are evaluated on the server per member (DECISIONS #2) by calling, for a scope
  built from that member, the same policy function that enforces each one (DECISIONS #38; the
  agreement is tested per role, never a role table):
  - `command.request`, `command.approve`, `command.abort`: the command review policy
    (`ReviewAccess`, which needs `:manage_mission`). Request authoring, review and group
    abort/cancel all enforce it. **Today that means organization admins only**; plain members get
    none of these.
    The two-person rule (D7) still forbids approving your own request.
  - `org.manage_members`, `org.invite`: `:manage_organization_members` (organization admins).

  When the server policy changes, these follow with no client change. The session reports the same
  names per organization (session.md).
- `invitations` holds the pending, unexpired ones **and** those decided or lapsed in the last 30
  days, so the inviter sees what happened: `status` is `pending | accepted | declined | revoked |
  expired` (a pending one past `expires_at` reads `expired`; a resend revokes the old one).
  `decided_at` is when it left pending (`null` while pending). Count only `pending` for the header.
  Members are sorted by name; invitations newest first. There is no presence or last-seen yet.

### `POST /invitations` (O2)

Body `{email, role: "member" | "organization_admin"}` (default `member`). Requires
`org.invite` (organization admin). It sends the invitation email when mail is configured.

- `201` returns the invitation (same shape as above) plus `delivery: "submitted" | "unavailable"`.
- Errors: `422 invalid_params` (`details.email` / `details.role`), `409 already_member`,
  `409 already_invited`, `403 forbidden`.

### People administration (O5)

All require `org.manage_members` (organization admin). An organization always keeps at least
one active admin.

- `PUT /people/:user_id {role: "member" | "organization_admin"}` → `200 {user_id, role, state:
  "active"}`. Errors: `422 invalid_params` (`details.role`), `404 member_not_found`, `409
  last_admin` (demoting the last admin), `403 forbidden`.
- `DELETE /people/:user_id` → `200 {user_id, role, state: "revoked"}`. The membership is revoked,
  not deleted (history keeps pointing at it); the person loses access to the organization on
  their next request (the organization reads as `404 organization_not_found` to them). Inviting
  them again restores the membership when they accept. Errors: `404 member_not_found`, `409
  last_admin`, `403 forbidden`.
- `POST /invitations/:invitation_id/resend` → `201` a fresh invitation (same shape as O2, new
  `id`): same email and role, a new link (the old one stops working), delivered again. Errors:
  `404 invitation_not_found` (not pending: accepted, revoked or expired), `403 forbidden`.
- `DELETE /invitations/:invitation_id` → `204`; the link stops working. Errors: `404
  invitation_not_found`, `403 forbidden`.
- **Per-person activity**: the organization audit read filtered to them, `GET /audit?actor_id=<user_id>`
  (AU1 below).

### Service identity writes (O6)

All require an organization admin who is a **person** (the same access as the O3 read; offer them
where O3 succeeds). A service identity never lists, issues, rotates or revokes service identities
(#281): the domain refuses it with `authenticated_user_required`, and the console's organization
scope already refuses services. Whoever issues or rotates must hold every capability the identity
has, or gets `403 capability_beyond_issuer {details: {capabilities}}` in ux U104's words (it can't
happen today: an organization admin holds every capability a service identity can get). The API token appears in the
response **once** (create and rotate); Cadence stores only its digest and can't show it again.
Responses carry `cache-control: no-store`.

- `POST /service-identities {name, capabilities: ["organization_admin"] | ["mission_admin"],
  mission_id?}` → `201 {service_identity: {id, name, capabilities, mission_id}, api_token}`.
  `organization_admin` covers all missions (no `mission_id`); `mission_admin` needs a `mission_id`
  of this organization. Errors: `422 invalid_params` (`name` 1-120 characters, `capabilities`,
  `mission_id`), `403 forbidden`.
- `POST /service-identities/:id/rotate` → `200 {service_identity, api_token}`. The old token
  stops working immediately; the directory's `key_created_at` becomes the rotation time. Errors:
  `404 service_identity_not_found` (not active), `403 forbidden`.
- `DELETE /service-identities/:id` → `204`. The identity is disabled: its token stops working and
  it leaves the directory (O3). Errors: `404 service_identity_not_found`, `403 forbidden`.
- `POST /service-identities/:id/accountable {user_ids: [user_id]}` → `204` (#280). Records people
  as accountable for the identity, for approvals. Use it for an identity issued before #280 with
  nobody on record. The acting admin is recorded too. Errors: `422 invalid_params` (`user_ids`: each
  must be a person in this organization), `404 service_identity_not_found`, `403 forbidden` (not an
  org admin, or not a person).
- **Accountability (#280, ux U100):** whoever creates an identity, and whoever rotates its key, is
  recorded as accountable for it, from the session, in the same transaction. Its acts then count as
  theirs wherever an approval kind refuses approving your own work: catalog imports, activation
  requests, contact plans (including approvals under an automation grant), command requests and
  change sets. An identity issued by another service counts as that service's people,
  transitively. If anyone in the chain is unknown, nobody can approve its work (`*_approver_authors_unknown`).
  The directory's `created_by` comes from this record, never from identity metadata.

## Comms reads (G1, T1, T2)

Stations (G1) also carry `suggested_code` (U25): a stem of the name, de-duplicated against the
mission's set codes (`Cadence.GroundNetwork.GroundStations.StationCode.suggest/2`). It's present only when `code` is
`null`, and the server never stores it; show it as a suggestion the operator confirms.

### `GET /missions/:mission_id/data-sources` (D1)

`{sources: [{id, display_name, kind, owner: "cadence" | "customer", status, health: {status:
"healthy" | "degraded" | "unknown", checked_at} | null, last_received_at, expected_interval_s,
stale, credentials: {status: "valid" | "expired" | "none", rotated_at} | null}]}`. Cadence-owned
sources come first, then by name.

- Sources include the platform-managed ones visible to the mission (the telemetry store and the
  projections).
- `health` is the worst current probe result across the source's logical sources. It's
  `unknown` once a probe is older than the source's max age, and `null` if the source was never
  probed.
- `last_received_at` is the newest `latest_receipt_time` across its watermarks, or `null`.
- `stale` is the server's call (U9): `null` unless the source declares
  `metadata.expected_interval_seconds` (then `expected_interval_s` carries it). No managed source
  declares one yet, so expect `null`.
- `credentials` is `null` for sources without a credential reference. There's no expiry data yet,
  so there's no `expiring`.
- **L11 additions (api-ops):**
  - Row fields:
    - `state: enabled | disabled` (the word form of `status`);
    - `shared`: `true` for a platform-shared source, which is read-only unless you're a
      platform admin in admin mode;
    - `logical_source: {key, label} | null`, `isolation_level`, `storage | null`;
    - `credentials_ref`: the reference with its middle elided, never material, or `null`.
  - `kind` is a closed set: `managed_tsdb | byo_tsdb | postgres | object_archive | projection`.
  - `permissions: ["data_sources.manage"]` (top level) when the caller passes the check the
    writes use (`Writes.may_manage?/3`: `operate_mission` and an organization admin, #1160), else `[]`. A
    member who can operate the mission but isn't an organization admin gets `[]`, and their writes
    are `403`.

### Data sources (L11): writes, and the reads behind them

All under `/missions/:mission_id`. They go through `Cadence.DataConnections.DataSourceWrites`, which
validates and authorizes every write. Only the organization's own sources and
bindings can be written. A platform-shared one needs a platform admin in admin mode, otherwise
`403 platform_source`. Each write answers with the source's D1 row as `source`.

- `GET /data-sources/options` → `{logical_sources: [{key, label}], kinds: [{key, label,
  requires_credentials}], isolation_levels: {<kind>: [{key, label}]}, storages: [{key, label}]}`.
  Registration offers `byo_tsdb` and `managed_tsdb`.
- `GET /data-sources/:id` → `{source, bindings: [{id, logical_source, data_source_id, status:
  active | disabled | superseded}], runs: [{job_id, kind: provision | deprovision | reconcile,
  status: queued | running | completed | failed | outcome_unknown, started_at, error | null,
  actions: [] | ["retry"] | ["requeue"]}]}`. Runs are the newest 20. `404 data_source_not_found`.
  - `source.tsdb_actions` (also on D1 rows): `[]` or `["provision", "reconcile",
    "deprovision"]`, the backend operations this source takes. Only a `byo_tsdb` source with an
    `org_isolated` or `mission_isolated` backend takes them. The page offers only these.
  - A run's `error` is `{code, message}` (since 11-14; it was a string). `code` is one of
    `tsdb_executor_not_configured`, `credentials_unavailable`, `worker_failed`, `requeued`,
    `outcome_unknown` and `run_failed` (the fallback); `message` is a sentence to show as is.
  - `outcome_unknown`: the run's real outcome was lost (it ran before the 11-14 jobs fix). It
    has no actions: nobody re-runs it from here.
- `POST /data-sources {display_name, logical_source, kind, isolation_level, storage,
  credentials_ref?, credential_provider?, endpoint_ref?, material_env_profile?,
  http_endpoint_env?}` → `201 {source}`.
  - The server mints an opaque id (`data_source_<26 random characters>`), never made from the
    name, so it says nothing about other organizations' sources (#1292). `display_name` is the
    name people read; two sources may share one. The platform-shared sources keep their fixed
    ids (`managed_questdb_primary`, ...).
  - `credentials_ref` is required for `byo_tsdb`. It is the organization's own name for its
    secret: unique within the organization, and another organization may use the same name
    without either one seeing the other (#1295).
  - `422 invalid_params` with `details.field`.
- `POST /data-sources/:id/disable` and `/enable` → `{source}`. `409 data_source_state {state}`
  when it's already in that state.
- `GET /data-source-bindings` → `{bindings: [{id, logical_source, realm, data_source: {id,
  display_name}, status, shared}]}`: the mission's own bindings first, then the platform-wide ones
  it falls back to (only for a logical source and realm it has none of its own for). Every binding
  view (`bindings[]` of a source, W3's `binding`) also carries `shared`: true for a platform-wide
  binding (no organization), which every mission without its own reads.
- `GET /data-source-bindings/:binding_id/blast-radius` (DECISIONS #90, ux U53; a platform-wide
  binding, a platform admin in admin mode; re-read it when the sheet opens) → `{binding: {id,
  logical_source, realm, from: {id, display_name}}, affected_missions, live_passes: {total, first:
  [{spacecraft_name, station_code | null, aos}]}}`. `affected_missions` counts the platform's
  missions with no active binding of their own for that logical source and realm; `first` is up to
  3 passes live now (AOS ≤ now < LOS), earliest AOS first. `403 platform_source` outside admin
  mode, `409 binding_not_shared` for a mission's own binding, `404 binding_not_found`, `503
  blast_radius_unavailable` when counting fails (the sheet then refuses to switch).
- `GET /data-source-bindings/:binding_id/events` (actors per #146's rule, #471: on an organization's binding a person is named only while an active member, and anyone else is `{id: null, name: null}`; never an email) → `{events: [{at, actor: {id, name} | null,
  kind: switched | registered | changed | enabled | disabled | superseded, from: {id,
  display_name} | null, to: …, reason | null, affected_missions | null, live_passes_total |
  null}]}`, newest first, 50. A platform-wide switch's entry carries its reason and counts. For a
  platform-wide binding outside admin mode, `actor`, `reason`, `affected_missions` and
  `live_passes_total` are `null` (the platform admins' record; tenants see what happened and when).
- `PUT /data-source-bindings/:binding_id {data_source_id, expected_data_source_id}` → `{binding}`.
  - `expected_data_source_id` (the source the sheet showed) is required: `422 invalid_params
    {field: "expected_data_source_id"}` without it.
  - `409 binding_changed {current_data_source_id}` when it's stale, checked by the switch action
    itself (every caller, not only this endpoint) and again under a row lock at the write.
  - `422` when the source doesn't serve the binding's logical source or isn't enabled.
  - The binding must be the mission's own, or (a platform admin in admin mode) a platform-wide one.
    A mission's own binding may point at its own or a shared source; a platform-wide binding only at
    a platform-shared source: `422 platform_target_required {field: "data_source_id"}` otherwise.
  - A platform-wide binding (#90) also takes `reason` (required, 1–500 characters),
    `expected_affected_missions` and `expected_live_passes_total` (the counts the sheet showed;
    required). The server recounts: if either differs, `409 blast_radius_changed` with the fresh
    blast-radius body in `details`, and nothing is switched. `422 invalid_params {field, <field>:
    sentence}` for a missing reason or count. Success is `{binding, recorded: {affected_missions,
    live_passes_total}}`, the counts recorded in the binding's event and in the platform audit
    (Admin › Audit).
- `POST /data-sources/:id/probe` → `{source, probe: {health: {status, checked_at} | null,
  reason | null}}`.
- `POST /data-sources/:id/credential {credentials_ref}` rotates to that reference (the reference
  only) → `{source}`.
  - The source's current reference gets a new version (its material was rotated behind it).
  - A new reference is registered the way Register does it, and the source points at it.
  - `422 invalid_params {field: "credentials_ref"}` for a reference that another source or
    mission holds.
- `POST /data-sources/:id/tsdb/provision | reconcile | deprovision` → `202 {source, run | null}`.
  - `run` is `null` for `reconcile`, which is synchronous.
  - Outside `tsdb_actions`, the answer is `409 data_source_state {state}` with a sentence:
    `managed` ("This source is managed by Cadence; its storage is provisioned automatically.")
    or `customer_owned` ("This source uses your own database as is; Cadence doesn't provision
    it.").
- `POST /data-source-runs/:job_id/retry | requeue` → `202 {run}`. Retry starts a failed run again;
  requeue puts a run stuck in running back in the queue. `404 run_not_found`.
- While any run is `queued` or `running`, poll `GET /data-sources/:id` (about every 5 s). The
  mission channel's `data_sources` invalidate covers binding and health changes, not run
  progress.

### `GET /missions/:mission_id/apps` (A1)

`{apps: [{key, name, description, installed, state: "installed" | "disabled" | "not_installed",
version, available_version, update_available, consequence_if_missing}], spacecraft_count,
permissions: ["apps.install"]}`. These are the applications installable on a mission, by name.

- No application installs on the whole mission today (Telemetry Decom works per spacecraft, CFDP
  is on the roadmap), so `apps` is `[]` and the console shows an empty state.
- Every app is installed, disabled and uninstalled with the verbs below; none is always on (the
  platform installation policy went with the Ops Console, #1176).
- `version` is the installed version, an integer (application versions are integers), or `null`
  when the app isn't installed.
- `available_version` is the version this deployment ships (an integer), set on every row.
  `update_available` is true when an installed or disabled app is behind it, by the registry's
  ordering; the server decides, so clients never compare versions.
- `spacecraft_count` is how many spacecraft an installation covers: the mission's active
  spacecraft (counted in SQL), or 1 under a spacecraft.
- Uninstall is accepted from `installed` and `disabled`, and keeps the app's configuration, so a
  later install picks it up (`application_installations_test.exs`, "retains configuration across
  disable, uninstall, and reinstall transitions").
- `consequence_if_missing` is always `null`: apps don't declare one yet.
- `apps.install` comes from the check the actions enforce (`:operate_mission`, so any mission
  operator today; DECISIONS #38).

Actions stay direct, not a change-set kind: an installation is a host lifecycle record with its own
audited lifecycle events.

- `POST /apps/:key/install`, `/disable`, `/uninstall` (empty body) return the app's row (same
  shape).
- Errors: `404 app_not_found`, `403 forbidden`, `422` with the domain's code (for example
  `application_dependency_missing`). Refetch on `invalidate` with `configuration`.
- Rows also carry (§11 L9) `status: {state: "active" | "not_installed" | "disabled" |
  "activation_pending" | "failed", label, version}`. `active`: installed and its status loads; `activation_pending`: an approval-pending activation request for its binding set
  (telemetry decom only today); `failed`: installed but its status can't be loaded. `label` is the
  app's own status words ("Monitoring") or `null`. While `activation_pending`, status adds
  `activation_request: {requested_by: {name} | null, requested_at}` (the open request; ux #77).
  Rows carry no surfaces: the console hosts no app surfaces (#672).

### `GET /missions/:mission_id/spacecraft/:spacecraft_id/apps` (§11 L19)

The apps installable on one spacecraft (today `spacecraft` and `telemetry_decom`) with **this
spacecraft's** installations: `{apps: [<A1 row>], permissions}`. `status` is the app's status
at this spacecraft. `activation_pending` counts only a decom request that names this spacecraft
(or names none: a mission-wide composition). Installations are per spacecraft, so the A1 verbs apply under this path: `POST
…/spacecraft/:spacecraft_id/apps/:key/install | disable | uninstall` → the row. `404
spacecraft_not_found` and A1's errors.

### Settings (ST1): `GET /missions/:mission_id/settings` and `GET /organizations/:organization_id/settings`

`{sections: [{key, title, purpose, fields: [field + {value, source: "mission" | "organization",
inherited_value}], locked, version: {version, at, actor: {name}} | null}], permissions:
["settings.edit"]}`.

- Sections come from the server's settings registry (Governance, Commanding, Pass review and
  `cadence.configuration`, the profile framing generations flag). A section with no console fields
  is left out, and so is a section whose owner can't be read (logged on the server).
- Fields use the kind-schema shape, with paths inside the section's value. Shares between 0 and 1
  (Pass review) have `unit: "ratio"`. At organization level each section's `fields` ends with an
  `allow_override` field ("Missions may override", boolean, `source: "organization"`,
  `inherited_value: null`).
- **Per field** (a85b1799e): at mission level a field's `source` is `"mission"` only when the
  mission's override sets that path; every other field is `"organization"` and its `value` is the
  organization's (the override is merged over it, so unset fields follow later organization
  changes). At organization level every field is `"organization"`. Governance fields the
  per-field migration kept read `"mission"` even where they equal the organization's.
- `inherited_value` is the organization's value (mission level only). `locked: true` means the
  organization doesn't allow an override: the fields then read the organization's values, all
  `"organization"`, whatever the mission stored.
- `version` is per section: there's no single settings version (`null` before the first save).
- **Who may change the approval setting (#233, user ruling 11-18).** In `cadence.governance`,
  `approval_requirement` (and `allow_override` at organization level) carry `allowed_values`:
  the values THIS viewer may save (the enum's own values; `true`/`false` for `allow_override`),
  `[]` when none. At mission level they also carry `can_inherit`: whether the viewer may clear
  the mission's own value (send `null`). Other fields carry neither key, which means no
  field-level limit.

  | Viewer | Organization level | Mission level |
  |---|---|---|
  | Organization admin (or a platform admin in admin mode) | both values; `allow_override` both | both values; `can_inherit: true` |
  | Mission admin (its own mission) | `[]` (a mission scope can't save there) | `["independent"]` (tighten, or pin an inherited `independent` so the mission stays strict if the organization loosens; ux), `[]` once the mission sets its own `independent`; never `direct`, even while it's in effect (pinning it loosens in advance; lead); `can_inherit` only when the organization's value isn't looser |
  | Operator | `[]` | `[]`; `can_inherit: false` |
  | Anyone, while the organization doesn't allow an override (`locked`) | as above | `[]`; `can_inherit: false` (an organization admin changes the organization's value) |

  A mission admin is a service identity's capability today; people are organization admins or
  members.

`PUT …/settings/:section_key` with `{values: {path: value | null}, expected_version}` saves
directly and returns `201 {version, state: "active"}`. `expected_version` is the section's
`version.version`, or `null` (or left out) to skip the check, as on a first save.

- **Mission:** only the paths sent change. A value sets that field for the mission; `null`
  removes it, so it follows the organization again. Paths not sent keep what's stored. When no
  field is left set, the section inherits entirely.
- **Organization:** the paths sent replace the stored ones; the rest keep their values. `null`
  isn't accepted (`422 invalid_params`, `details.values`). `allow_override` is sent as a path.

Errors: `422 invalid_params` (an unknown path in `details`, or `details.values` for a value the
section refuses), `409 version_conflict` (with `details.expected_version`, the section's current
version; also when another save lands between the read and the write), `409
settings_enforced_by_organization`, `404 settings_section_not_found`, `403 forbidden`, and
`422 settings_write_unconfirmed` / `422 settings_unavailable` when the section's owner fails or
can't be read (retry). Edit needs `settings.edit`, derived from the enforcing check
(`:manage_settings`, #1159): a mission operator for a mission's settings, an **organization admin**
for the organization's (`GET /organizations/:id/settings` sends `permissions: []` to a member, whose
`PUT` is `403 forbidden`). Reading is any active member's.

The approval setting adds two 403s (#233; ux U96 words, by the level saved). A refused change
writes nothing:
- `403 approval_policy_change_requires_organization_admin`: loosening a mission's setting ("Not
  saved: only an organization admin can let changes on EARENDIL apply without approval."), or
  any change to the organization's ("Not saved: only an organization admin can change the
  organization's approval setting."). A non-admin's save to the organization's governance
  section answers that second line too, with code `forbidden`.
- `403 approval_policy_change_requires_mission_admin`: an operator's tightening or no-change save
  ("Not saved: only a mission admin or an organization admin can change approval settings.").
- While the organization doesn't allow an override, every mission save, an organization admin's
  included, is `409 settings_enforced_by_organization`. A stale version is refused first
  (`409 version_conflict`).
- `409 approval_tightening_suspends_grants` (#499): the save tightens a mission's setting to
  'independent' (a mission save, or an organization save for each mission it moves that way), and
  that suspends the mission's automation grants that went active on one approval. Nothing is
  written. `details: {grants: [{id, mission: {id, name}, service: {id, name | null},
  allowed_actions, valid_until}], digest}`: an organization save lists every mission's grants.
  Save again with `acknowledged_suspensions: digest` (the same `PUT` body plus that key) to
  suspend them with the setting, in one transaction; a list that changed meanwhile (a grant made,
  revoked or changed) answers this 409 again with the new list. The digest is sha256 of
  `[1, [[id, sha256, state], …]]` sorted by id. Loosening never resumes a grant (see
  [scheduling.md](scheduling.md), automation grants).

### `GET /missions/:mission_id/routing-rules/groups` (pass-2 #10)

`{groups: [{transport: {id, name}, direction, role, enabled_count, disabled_count,
spacecraft_count}]}`: active routing rules grouped by transport, direction and role, sorted by
transport name. A thousand per-spacecraft rules read as a few lines; `GET /routing-rules` with
`transport_id`, `direction` and `role` lists one group's rules.

Edits go through change sets (`ground_station` and `transport` kinds; see changes.md). Refetch on
`invalidate` with `configuration` or `spacecraft`.

- `GET .../ground-stations` → `{stations: [{id, display_name, code, provider, region,
  lifecycle_state, transport_count, routing_rule_count, health}]}`. Only active stations are
  listed, unless `?include_archived=true` (U82: archived ones follow the active ones, with
  `lifecycle_state: "archived"`). Pickers use the default. `code` is the station's short code (2–8 capitals/digits, unique per mission).
  `transport_count` and `routing_rule_count` are **`null`** because the model has no
  station↔transport link yet. `health` is `null` (not tracked; show "not reported").
  Each station also carries its geometry for pass prediction (#890):
  - `location`: `{latitude_deg, longitude_deg, height_m, source}` or `null`. These are WGS84
    geodetic degrees and metres above the ellipsoid. `source` is `"mission"` when the mission
    set it, or `"provider"` when it is the provider's report. The mission's location always
    wins; `null` means neither has one, so no passes can be predicted there.
  - `provider_location`: `{latitude_deg, longitude_deg, height_m, reported_at}` or `null`. It
    is what the provider's inventory last reported, shown even when the mission's location is
    in use, so a difference can be seen. `reported_at` is the time of the last sync that
    reported it. A sync that lists the station without a location, or no longer lists it,
    clears it to `null`.
  - `elevation_mask_deg`: a number, 5 unless the mission set it. Passes are predicted above it.

  Active stations in the same mission share one reference namespace for station IDs, codes and
  `metadata.provider_station_ref`. A station without a code can also claim its string
  `metadata.code`. A new or changed reference already claimed by another station produces the
  field error code `ground_station_ref_used_by_station` at preview or apply, with the proposed
  field's path and `details: {ground_station_id, ground_station_name}` for the station already using it.

  The mission sets the location and mask in the `ground_station` change-set document, using
  `latitude_deg`, `longitude_deg`, `height_m` and `elevation_mask_deg` (numbers; the kind schema
  lists them with units and ranges).
  - Latitude must be −90 to 90 and longitude −180 to 180, and the two come together.
  - Height is −1,000 to 10,000 m, and 0 when left empty.
  - The mask is 0 to 89.9.
  - Clearing all three location fields removes the mission's location. Pass prediction then
    falls back to the provider's.

  A provider's report never changes the document. It arrives with the provider's inventory
  sync, as an optional `location` on each listed station (the simulator reports one for each of
  its stations).
- `GET .../transports` → `{transports: [{id, display_name, version, origin, transport_kind,
  direction_capability, lifecycle_state, station: null, routing_rule_count}]}`.
  `routing_rule_count` counts active rules using the transport; `station` is `null` for the same
  reason as above. Active only by default; `?include_archived=true` adds archived ones after the
  active ones (U82).
- `GET .../transports/:transport_id` → `{id, version, lifecycle_state, delivery_auth, document:
  {display_name, origin, transport_kind, direction_capability, configuration,
  mission_provider_id, mission_provider_version, service_profile_ref, delivery_profile_ref}}`.
  `document` is exactly what the `transport` change-set kind loads, so prefill the edit form from
  it and stage `changes: [{path, value}]` on the same paths. The four provider fields are a
  provider-managed transport's provider and exact profile refs (`{id, version}`), `null` for a
  direct one. `delivery_auth` is `mtls` or `plaintext` for a
  provider-managed transport (how its deliveries authenticate, #1105) and `null` for any other
  origin. `404 transport_not_found`.
- `GET .../routing-rules?spacecraft_id=&transport_id=&direction=&role=&limit=&cursor=` → `{rules: [{id, display_name,
  purpose, direction, role, enabled, active, spacecraft: {id, name}, transport: {id, display_name,
  version}}], total, next_cursor}`. Sorted by spacecraft name, then rule name; `total` counts the
  rules the filters match. `direction` (`inbound`, `outbound`, `bidirectional`) and `role`
  (`primary`, `candidate`, `contributing`) name a routing group with `transport_id`; another value is
  `422`. `limit` is 1–500
  (default 100); pass `next_cursor` back as `cursor`, and `null` means the last page. This changes with
  DECISIONS #3 (rules on the profile).

## `GET /api/v1/missions/:mission_id/providers`

`{providers: [{id, name, provider_type, version, policy_mode, account: {id, name} | null, grant: {id,
version, state: "active" | "revoked"} | null, status: {lifecycle_state, last_validated_at,
last_synced_at}, health: {validate: <health>, sync: <health>}, station_count, ephemeris}],
permissions}` for the Stations · Providers tab, sorted by name.

- `account` is `null` exactly when `grant` is (older, direct bindings with no account).
  `account.name` is `null` for members (only organization admins can read accounts).
- `grant` is `null` only for a provider bound without an account grant (older, direct bindings).
  `grant.version` is the grant version the provider was **bound at**, not the grant's current
  version. `state` is the grant's current state: a revoked grant leaves the provider in place but
  unusable until it's archived or rebound.
- `policy_mode` is always one of the two keys: a policy recorded without a mode reads
  `approval_required`, which is how the domain applies it.
- `<health>` is `{status: "healthy" | "failed" | null, checked_at | null, error | null}`, the
  provider's own record of its last validate and sync. `null` means never checked. `error` is a
  sentence for a person, not provider evidence.
- `station_count` counts active stations whose `provider` is this provider's name.
- `ephemeris` (#968, #974) is `{orbit_source, uploaded, failed, not_ready, pending, lookup,
  norad_id_missing}`.
  It says how the provider gets orbits and counts its bound spacecraft by state: counts from one
  grouped query, never rows.
  - **Who is counted.** Every spacecraft that has a current element set and is bound to this
    provider, through an active, enabled downlink routing rule on one of its provider-managed
    transports. The buckets add up to exactly that number. A spacecraft with no current element
    set is in no bucket.
  - **`orbit_source`** is what the provider's latest version declared:
    `"accepts_ephemeris_upload"`, `"looks_up_by_norad_id"`, or `null` when it declared nothing
    (or hasn't synced). A version with `null` behaves as `looks_up_by_norad_id`, so a current
    set without a NORAD id is still counted as `norad_id_missing`, never left silent.
  - **Each spacecraft is bucketed by the version its route's transport pins** (the highest when
    two differ), not by the latest. While some routes still pin an older version with another
    source, one provider can have counts in both the upload buckets and the lookup buckets.
    When the highest pinned version's route isn't ready but a lower one's is, the run uses the
    lower version, and its outcome (`uploaded`, `lookup` or `norad_id_missing`) counts as
    usual; the pair moves to the higher version within an hour of that route becoming ready.
  - `uploaded`: the provider holds the spacecraft's current element set, sent to the pinned
    provider version and the spacecraft's current provider-side ref.
  - `failed`: the last upload of the current set, to that same version and ref, failed. It is
    retried with backoff (1, 5, 15, 60 and 360 minutes, then every 6 h). Its reason is a closed
    code (the list under the endpoint below); a provider's own text is never stored or shown.
  - `not_ready`: a routing rule binds the spacecraft to the provider, but no route to it is ready
    (for example the provider version isn't validated, or its profiles aren't synced), so nothing
    was sent. Its reason is a closed code, the scheduling refusal on that provider's own routing
    rules (the list under the endpoint below). It is re-checked every hour. It clears when a route becomes ready: an
    upload provider's pair then reads `uploaded` (or `failed`), a lookup provider's `lookup` or
    `norad_id_missing`. A change of element set, pinned version or ref makes it `pending`.
  - `pending`: no run has recorded an outcome for the current set, pinned version and ref yet,
    for any orbit source. Either the pair is new (a provider newly bound or ready), a newer
    element set arrived, or the target changed since the last outcome (a new provider-side ref,
    or the transport now pins another provider version). The upload job, or within 10 minutes
    the reconcile sweep, runs it: an upload provider is sent the set, and a lookup provider is
    recorded as `lookup` or `norad_id_missing`.
  - `lookup`: the run found the provider looks the orbit up by NORAD id, and the current set
    carries one.
  - `norad_id_missing`: the run found the provider looks orbits up by NORAD id, but the current
    set has none, so it can't find the spacecraft.
  - Show every non-zero bucket: none is guaranteed to be 0 for a given `orbit_source`.
  - An archived provider counts nothing, even while a route still pins an older active
    version: archiving takes it out of the counts, the findings and the uploads together.
- `permissions`: `["providers.manage"]` for mission admins (`:manage_mission`), else `[]`.
- Spacecraft in a `norad_id_missing`, `failed` or `not_ready` bucket also raise a grouped Now
  item, `provider_ephemeris` (ops.md), whose spacecraft list is paged by the read below.
- Live: refetch on `invalidate` with `providers` (#972), and with `stations` for
  `station_count`. `providers` is published once per ephemeris upload run that changed anything
  these reads show for any spacecraft (its state, reason code, element set, versions, ref,
  attempts, next retry or since), after a provider is created or archived (archiving publishes
  `attention` too), and after every validate or sync, failed or not, including the scheduled
  ones.

## `GET /api/v1/missions/:mission_id/providers/:provider_id/ephemeris/spacecraft`

The spacecraft of one `provider_ephemeris` cause (#972), paged by spacecraft id. Mission members
can read it, like the providers read.

- Query:
  - `cause` (required): `norad_id_missing`, `failed` or `not_ready`.
  - `reason`: one closed code from the lists below, for `failed` or `not_ready` (the item's
    `reason`); ignored for `norad_id_missing`. **Without `reason`**, a `failed` or `not_ready`
    page lists every member of that cause across all codes, still ordered by spacecraft id, each
    row with its own `reason`.
  - `cursor`: the previous page's `meta.next_cursor`. `limit`: 1 to 200, default 50.
- `200 {data: [{spacecraft: {id, name, scid}, reason, detail, attempts, next_retry_at, since}],
  meta: {next_cursor}}`, ordered by spacecraft id; `next_cursor` is `null` on the last page.
  - `reason` is the outcome's closed code (below), `null` for `norad_id_missing`.
  - `detail` is a fixed sentence for that code, written by the server from the code alone, so it
    never carries a provider's own words or evidence (Cadence doesn't store those). `null` for
    `norad_id_missing`.
  - `attempts` is the failed upload attempts so far for this set and target (0 otherwise).
  - `next_retry_at` is when it is retried or re-checked (`null` for `norad_id_missing`).
  - `since` is when the spacecraft **entered** this outcome. A re-check or a retry that finds
    the same outcome (same status and code, for the same element set, pinned provider version
    and ref) keeps it; any change resets it. So a pair stuck for three days reads three days.
- A spacecraft is listed only while its outcome still holds for its current element set,
  pinned provider version and ref, the same rule as the `ephemeris` buckets. A cause with no
  spacecraft left answers an empty page.
- **`failed` codes**, one per `ProviderError` category, plus two of Cadence's own:
  `provider_invalid_request`, `provider_authentication_failed`,
  `provider_authorization_failed`, `provider_unsupported_capability`, `provider_not_found`,
  `provider_conflict`, `provider_no_capacity`, `provider_not_ready`, `provider_rate_limited`,
  `provider_unavailable`, `provider_timeout`, `provider_ambiguous_outcome`,
  `provider_malformed_response`, `provider_error`, `provider_version_not_found` (the pinned
  provider version is gone) and `other` (any other failure).
- **`not_ready` codes**, the scheduling refusals on a routing rule that binds the spacecraft to
  this provider:
  - `mission_provider_not_validated`, `mission_provider_not_active`,
    `mission_provider_archived` (listed for completeness: an archived provider leaves these reads,
    #985), `mission_provider_not_found`, `mission_provider_profiles_not_synced`;
  - `provider_service_profile_not_active`, `provider_delivery_profile_not_ready`,
    `provider_profile_version_not_available`, `provider_profile_direction_not_supported`,
    `provider_profiles_not_compatible`, `provider_route_not_ready`,
    `invalid_provider_profile_reference`;
  - `transport_not_found`, `transport_not_active`, `transport_provider_snapshot_mismatch`,
    `transport_runtime_profile_mismatch`, `transport_runtime_profile_not_materialized`,
    `direct_transport_not_provider_schedulable`;
  - `missing_downlink_path`, `contact_link_assignment_not_found`,
    `contact_path_template_not_found`, `source_endpoint_not_found`,
    `missing_provider_spacecraft_reference`;
  - plus `spacecraft_not_found` (a spacecraft-wide refusal), and `no_ready_route` when no
    refusal names this provider's rule or a refusal's code isn't one of these.
- An archived provider has no members: archiving takes it out of the findings and counts, even
  while a route still pins an older active version.
- Errors: `422 invalid_params` with `details.field` `cause` or `limit`; `404 provider_not_found`
  for an unknown or archived provider.
- Live: refetch on `invalidate` with `providers`.

## Mission providers (L12): `/api/v1/missions/:mission_id/providers` (owner: api-ops)

Every write needs `providers.manage` (mission admins; organization admins qualify), else `403
forbidden`. Each answers with the provider's row as the list shows it.

- `GET /options` → `{grants: [{id, version, account: {id, name, provider: {key, label}},
  allowed_stations: [..] | null, allowed_services: [..] | null}], policy_modes: [{key, label}],
  deadline_behaviors: [{key, label}]}`. `grants` are this mission's active account grants.
- `POST /` `{grant_id, display_name, policy_mode, deadline_behavior?, permitted_resource_refs?:
  [..], bounded?: {approved_station_substitutions?: [..], minimum_retained_duration_seconds?,
  maximum_earlier_start_shift_seconds?, maximum_later_start_shift_seconds?,
  maximum_earlier_end_shift_seconds?, maximum_later_end_shift_seconds?}, expected_grant_version?}`
  → `201 {provider}`.
  - The provider's type, URL, credential and environment come from the granted account version.
  - `bounded` is read only for `policy_mode: "bounded_automatic"`.
  - `409 grant_revoked`; `409 grant_changed {version}` when `expected_grant_version` is stale.
  - `422 invalid_params` names the field: `grant_id` (unknown, or another mission's),
    `display_name` (1 to 120 bytes after trimming, so fewer characters outside ASCII),
    `policy_mode`, `deadline_behavior`,
    `permitted_resource_refs` (outside the grant's or account's stations, or malformed),
    `approved_station_substitutions`, or `bounded` (a shift limit).
- `POST /:id/validate` → `200 {provider, result: {ok, message | null}}`.
- `POST /:id/sync` → `200 {provider, result: {ok, stations: int | null, message | null}}`.
  - `stations` is how many ground stations the provider listed.
  - A successful sync also rewrites the stations' provider availability.
- Validate and sync are **results, not errors**: a provider that refuses, can't be reached or
  doesn't support the call answers `200` with `ok: false` and a sentence in `message`, and the
  row's `health` says `failed`.
  - Both call the provider inline and give up after **25 s**: `ok: false`, "The provider didn't
    answer in time." Show "Contacting the provider…" while waiting.
  - The provider's late answer, if one comes, replaces that in the row's `health`.
- `POST /:id/archive` `{reason, leave_live_reservations?}` → `200 {provider}`
  (`status.lifecycle_state: "archived"`).
  - Works when the grant was revoked.
  - By default, upcoming and running reservations block archive across all versions of the
    mission provider. The `409 provider_has_live_reservations` details follow the in-use shape.
    `entity` has `kind: "provider"`, `id` and `name`. `uses.booked_passes` has the full `count`,
    `next_at` and up to 10 `items`, ordered by `starts_at` then `id`. Each item has the pass
    `id` (the reservation id), `scheduled_contact_id`, `spacecraft_id`,
    `spacecraft: {id, name, scid}`, `starts_at`, `ends_at` and reservation `state`.
  - With the explicit boolean `leave_live_reservations: true`, Cadence archives the provider,
    records each live reservation as `abandoned_by_archive` and cancels its local schedule.
    Cadence retains the provider's last reported status and records the actor, reason and
    reservation IDs in the provider audit. The archive sends no provider cancellation.
  - Existing history keeps its pinned provider version. New bookings, cancellations and
    reservation refreshes refuse the archived provider with `mission_provider_archived`.
  - The mission attention feed shows one `provider_archive` item per provider while any
    abandoned booking's window remains open. It includes `title`, `provider: {id, name}`,
    `reservation_count` for all such bookings, and up to 10 `passes` in the same shape and
    order as the refusal's items. The item resolves as `expired` at the end of the last window.
  - `422 invalid_params {reason: "Say why."}`.
  - `422 invalid_params {leave_live_reservations: "Use true or false."}` for a non-boolean choice.
- `404 provider_not_found` for an unknown or archived provider.

#### Provider delivery credentials (#991)

Use `/api/v1/missions/:mission_id/providers/:provider_id/delivery-credentials/:binding_id`.
The binding ID is the stable transport ID, shared across versions of that transport. Issue and
rotate require an active provider-managed transport in this mission, owned by the provider in
the path. The credential reference belongs to that mission provider, account grant and binding.
These routes use the console mission pipeline and a person's session (never a service
identity). Any mission operator reads the credential (#1105): it holds fingerprints and validity,
never key material. Issue, rotate, revoke and downgrade need an administrator. Mutations also
require the session's CSRF token.

| Method and suffix | Request and response |
| --- | --- |
| `GET` | Returns `200 {data: credential, meta: {permissions}}`. `data` is `null` while an active provider-managed transport of this provider has no credential issued yet; an unknown binding, or one of another provider, is `404 delivery_credential_not_found`. `permissions` is `["delivery_credentials.manage"]` when the reader may issue, rotate, revoke and downgrade, else `[]`. |
| `POST /issue` | Send `csr_pem` and `reason`. Returns `201 {data: {credential, certificate_pem, issuer_certificate_pem}}`. |
| `POST /rotate` | Send a CSR for a fresh key, the current `expected_generation` and `reason`. Returns `200` with the same fields as issue. |
| `POST /revoke` | Send `reason` with either a `fingerprint` or `target: "binding"`. Returns `200 {data: credential}`. |
| `POST /downgrade` | Send the transport's `expected_version`, a plaintext `delivery_profile_ref: {id, version}` and `reason`. Returns `200 {data: {version, delivery_auth: "plaintext"}}`. The replacement must supply a valid source allowlist. |

The credential contains `credential_ref`, `provider_binding_id`, nullable `retired_at` and
`generations`. Each generation has `generation`, the SHA-256 certificate `fingerprint`
(lowercase hexadecimal), `state` (`current`, `previous` or `revoked`), `expires_at` and
nullable `overlap_ends_at` and `revoked_at`. The read returns the current and previous
records when present and the most recent revoked record, newest generation first. Dates use
ISO 8601 UTC. A stale expected generation or transport version returns `409 version_conflict`.
`within_acceptance_window` is false after expiry, the previous generation's overlap cutoff or
revocation. It describes the certificate's time window and lifecycle.

Issue accepts `initial_enrollment`. Rotate accepts `scheduled_rotation`,
`suspected_compromise` or `operator_requested`. Revoke accepts `suspected_compromise`,
`retired_binding`, `end_overlap` or `operator_requested`. Downgrade accepts
`provider_compatibility` or `operator_requested`. Reasons and actor identity are recorded in
the provider audit trail. A compromise rotation revokes both outgoing generations as it installs
the replacement. Revoking the current generation also ends any overlap unless the operator
explicitly sends `keep_previous: true` for a reason other than `suspected_compromise`. A
compromise revocation with `keep_previous: true` returns `422 invalid_params`.
Revoking a binding permanently retires that transport ID for enrollment. If the grant changes,
retire the old binding and enroll against a new transport.

Two codes refuse turning mutual TLS off, each as `422 invalid_params` with `details.reason`:

- `invalid_delivery_downgrade`: the downgrade request itself doesn't fit (a missing field or
  reason, a transport not on `mtls`, or a replacement profile that isn't `plaintext`).
- `delivery_auth_downgrade_required`: a new transport version would move `delivery_auth` from
  `mtls` to `plaintext` and Cadence can't approve it. From Downgrade, the replacement isn't a
  listening delivery with a valid provider source allowlist. From any other transport write (the
  form, a change set, a provider-version move), it means mutual TLS is only turned off through
  Downgrade, which records a reason.

The provider generates and retains the private key. Cadence verifies proof of possession,
assigns the certificate subject and extensions, and returns the signed client certificate and
issuer certificate for installation at the provider. Supported CSR keys are P-256, P-384,
P-521 and RSA of at least 3072 bits, with SHA-256 or stronger signatures. The leaf starts
five minutes before issuance to allow for clock skew and expires within 30 days of issuance.
A routine rotation retains the previous fingerprint for up to 24 hours, bounded by its
certificate expiry. To enable issuance, set the application configuration
`:cadence_ground_network, :provider_delivery_issuer` with `issuer_reference` and a `secret_backend` that
resolves purpose `provider_delivery_issuer` to `certificate_pem` and `private_key_pem`.
Provision a dedicated deployment client CA in that backend.

To activate mTLS, select a delivery profile that advertises the mode for the enrolled binding.
Cadence checks the credential's owning provider and transport at save and again at runtime.
A listener resolves its server certificate, private key and trusted client CA from the
`:cadence_platform, :provider_delivery_listener` secret reference under purpose
`provider_delivery_listener`. The material keys are `certificate_pem`, `private_key_pem`
and `client_ca_pem`. Use a server certificate whose SAN matches the provider's target.
Development stack startup creates separate local client and server roots and a loopback server
leaf in the slot's private directory outside the repository.

One listener endpoint uses one authentication mode. In mTLS mode, a source allowlist is an
additional check when supplied. Plaintext listeners always require a source allowlist.
Handshake refusals use the existing listener refusal read, with bounded reasons such as
`certificate_required`, `unknown_leaf`, `wrong_binding`, `revoked`, `expired`,
`stale_index` and `mode_mismatch`.

## `GET /api/v1/missions/:mission_id/config/kinds/:kind/schema`

`{kind, fields: [{path, label, type, unit, enum, range, default, required, help, visible_when}]}`
for generating change-set edit forms. `kind` is `ground_station`, `transport`,
`spacecraft_profile`, `spacecraft`, `derived_telemetry` or `limit_definition`; anything else gets
`422 invalid_params`.

- `ground_station`: `display_name` (required), `code` (required for new stations, `pattern`
  `^[A-Z0-9]{2,8}$`, unique per mission), `provider` (an `enum` of the mission's provider names when
  the mission has providers, otherwise free text), `region`.
- `transport`: `display_name`, `transport_kind`, plus each transport kind's configuration fields
  on the **stored document's paths** (today `tcp_socket`: `configuration.mode`,
  `configuration.direction_capability`, `configuration.host`, `configuration.port`,
  `configuration.framing.mode`, `configuration.framing.fixed_message_bytes`,
  `configuration.reconnect.policy`, `configuration.tls.enabled` (boolean),
  `configuration.expected_peer_addresses`). They match the transport detail `document`, so stage
  edits to exactly these paths.
  - `configuration.expected_peer_addresses` (#990, DECISIONS #115) is the listening endpoint's
    source allowlist: the IP addresses or CIDR ranges the provider connects from. It shows only
    when `configuration.mode` is `listen` and is required there: a listening transport without it
    is refused at stage with "A listening transport needs its allowed source addresses: the IP
    addresses or CIDR ranges the provider connects from." A bad entry is refused naming it ("Allowed
    source addresses: \"x\" is not an IP address or CIDR range."), and so is an entry that
    allows every address (`0.0.0.0/0`, `::/0`, `::ffff:0:0/96` or any spelling of them): "Allowed
    source addresses: \"0.0.0.0/0\" allows every address." Stage it as text (comma or space
    separated) or a list; the stored document holds a sorted, de-duplicated list in
    `address/prefix` form (`["10.0.0.0/8", "198.51.100.7/32"]`), which the form shows joined with
    commas. Client mode keeps none.
  - On a running listener, a peer outside the list is refused before Cadence reads from it and
    counted on the contact's listener refusals with reason `peer_not_allowed`.
  - A provider-managed transport takes the list from its delivery profile's
    `egress.source_addresses` (the provider's half of the connection). A delivery profile that
    can't supply one refuses on `delivery_profile_ref` with a named `code`:
    `provider_egress_addresses_missing` (none, or an empty list),
    `provider_egress_addresses_too_broad` (an entry allows every address) or
    `provider_egress_addresses_invalid` (an entry isn't an address or range). The transport
    provider-options read lists such a delivery with `egress_addresses_ready: false` (every other
    delivery has `true`), so the form can say why before it's chosen.
- `spacecraft_profile` (8f, New profile): `display_name` (required), then the profile detail's
  section fields on the kind's document paths: `downlink_protocol`, `uplink_protocol` (both
  required), `packet_protocol`, `frame_parameters.{frame_size, secondary_header_length,
  insert_zone_length, ocf_length, fecf, truncated_primary_header}`, `catalog_revision_id`
  (`reference`; `enum` = the mission's catalog revisions, newest first, labelled "rev 4 · imported
  11-10"; no `enum` when there are none). Each field adds `section` (`profile | framing |
  catalog`). Labels, units, ranges and help match the profile detail's. Routing rules,
  applications and metadata aren't in it (their own editors). The kind still validates on stage
  (e.g. frame lengths per protocol).
- `spacecraft` (§11 L17): `display_name` (required), `scid` (integer 0–1023), `spacecraft_type_id`
  (`enum` of the mission's shared profiles, labelled by name), `spacecraft_type_version` (integer;
  empty means the profile's latest), all with `section: "identity"`. Then `commanding_enabled`
  and `telemetry_enabled` (boolean, `section: "switches"`, `help` = ux's U40 text). See "Spacecraft
  edits" above for the staging rules.
- `limit_definition` (#77 stage 2, domain c495f6d9f; staged once it's registered at tonight's
  restart): `point_id` (required, `create_only`; a catalog point or a live derived point),
  `limit_set_name` (required, `create_only`, default `DEFAULT`), then `thresholds.red_low`,
  `thresholds.yellow_low`, `thresholds.yellow_high`, `thresholds.red_high` (**`type: "number"`**,
  new in the field shape; each optional).
  - Ordering rule: red low ≤ yellow low < yellow high ≤ red high where present. Errors come back on
    `thresholds`.
  - A create gets a deterministic `entity_id` (`limit_definition:<hash of point + set>`), so leave
    `entity_id` out. A create for a point and set that are live now is refused at staging, as a
    `point_id` field error ("Limits for BATT_V already exist. Edit them instead."; domain 63206b13d).
    If they become live after staging, apply reports the `entity_exists` conflict.
  - Delete = **retire**: evaluation stops and the history stays; re-adding continues it.
  - HOLD `limit_alarm_active` (acknowledge): `details {point_id, limit_set_name, severity:
    critical | caution, episode_id}` (U43 sentence).
- `derived_telemetry` (#77 stage 1, domain 5504322a8): `point_id` (required, 1–240, **`create_only:
  true`**: show it on create, read-only after), `point_name` (1–240), `expression` (required,
  1–8192, **`type: "text"`**: a multiline editor). `metadata` isn't in the form and is kept as it is.
  New in the field shape: `create_only` (absent elsewhere) and the `text` type. Ops: create, update
  (`changes` on `point_name` / `expression`) and delete (= **retire**). Field errors come back on
  `expression` (parse, stateless, unknown point) and `point_id`. Retiring a point another live
  point reads is the blocking HOLD `derived_point_in_use` (U42 sentence; `details {point_id,
  used_by: [{point_id, name, definition_id}]}`).
- `visible_when: {path, equals}` says when to show a field (for example `frame_size` only when
  `configuration.framing_mode` is `fixed_size`, and each kind's fields only for its
  `transport_kind`).

### `GET /service-identities` (O3)

Organization admins only (`403 forbidden` for members).

```json
{"data": {"service_identities": [{"id": "…", "name": "Ground segment ingest",
  "scope_summary": "Telemetry write · Earendil", "capabilities": ["telemetry_write"],
  "mission": {"id": "…", "name": "Earendil"}, "last_used_at": null,
  "key_created_at": "2026-10-19T02:29:00Z"}],
 "rotation_policy_days": null}}
```

Only active identities are listed. `last_used_at` is always `null` (token use isn't tracked yet),
and `rotation_policy_days` is `null` (there is no rotation policy model). `mission` is `null` for
organization-wide identities ("· all missions" in `scope_summary`).

## Archiving transports and ground stations (ux U82)

Archive is `action: "delete"` on the `transport` or `ground_station` kind through `POST
/config/stage`, for either transport origin. Once applied the item can't be chosen for new routes
or passes; its history stays. Archiving a transport also releases the provider profile created
from it (its listen port is free again). The change list, preview and history name a station
`Inuvik · INU` (its name alone without a code).

Something still using the item refuses the archive with `409 in_use`, the same details at every
moment: at stage (nothing staged), and at submit or review when it became used after staging (the
set reopens; nothing applied):

```json
{"entity": {"kind": "transport" | "ground_station", "id": "…", "name": "INU S-band" | null},
 "uses": {
   "routes":         {"count": 1, "items": [{"routing_rule_id", "name": null, "spacecraft": {"id", "name"},
                                             "station": {"id", "code", "name"} | null, "direction": "downlink"}]},
   "profile_routes": {"count": 0, "items": [{"profile": {"id", "name"}, "rule_id", "label": null}]},
   "booked_passes":  {"count": 0, "next_at": null},
   "listening_now":  {"count": 0, "items": [{"realized_contact_id", "spacecraft": {"id", "name"},
                                             "station_code": null, "starts_at"}]},
   "transports":     {"count": 0, "items": [{"id", "name"}]}}}
```

Every kind is always present; `count` is the full number and `items` at most 3. An item is listed
only when the name its line needs exists (a route's or pass's spacecraft name, a profile's name, a
station's transport name); otherwise it is only counted. A station archived together with its
transports (one stage, or already staged in the open set) isn't refused for them.

## Source endpoints

Mission admins use the session-authenticated `/api/v1/missions/:mission_id` routes to manage
ingress identity mappings. POST requests require the session's CSRF token.

- `GET /source-endpoints` lists mission endpoints.
- `GET /spacecraft/:spacecraft_id/source-endpoints` lists only endpoints assigned to that spacecraft.
- `GET /source-endpoints/:source_endpoint_id` reads one endpoint in the mission.
- `POST /source-endpoints` creates a mission endpoint, optionally assigned to a spacecraft.
- `POST /spacecraft/:spacecraft_id/source-endpoints` creates an endpoint assigned to the route's spacecraft.

Lists accept `page` (default 1) and `page_size` (default 50, maximum 100). The response contains
`data` and `meta` with `page`, `page_size`, and `total_count`. Creation accepts a
`source_endpoint` object with `source_ref`, `display_name`, optional `scid` and `metadata`, and
an optional `spacecraft_id` on the mission route. The server generates `source_endpoint_id` and
returns it with the stored endpoint. Supplying the ID on create returns `422 invalid_params`.

A non-empty `source_ref` identifies an endpoint within its mission and spacecraft scope. Repeating
that reference returns the existing endpoint with its saved attributes.

The source endpoint read includes `relay`, either `null` or an object
`{origin_spacecraft_ids: [string]}`. The endpoint's own spacecraft is implicit and should
be omitted from the list. Repeating it is harmless.

Use the mission's existing configuration change-set endpoints to update the relay on an
existing endpoint. Stage an update of kind `source_endpoint`, with the endpoint ID in
`entity_id`, and a change at `relay.origin_spacecraft_ids` containing the origin IDs.
An empty list or setting `relay` to `null` switches it off. The direct create endpoints
refuse a `relay` field with `422 invalid_params` and reason `requires_change_set`.
The change set follows the mission's approval policy and shows origin spacecraft names
and SCIDs in review.

Preview and apply report both errors at `relay.origin_spacecraft_ids`.

- `relay_origin_not_in_mission` means a declared spacecraft is absent from the mission.
- `relay_origin_without_scid` means a spacecraft in the effective set has no SCID.
  The check includes the endpoint's own spacecraft when one is assigned.
