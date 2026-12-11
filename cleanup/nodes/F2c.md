# F2c Time-format codemod, batch C, and the identity-label guard
Status: DONE
## What changed
- 12 files in audit, auth, catalog/approval, changes, kit, sources, spacecraft/configuration converted to `formatIsoDay`, `formatMonthDay`, `formatWhen`, `formatCount`; no hit remains outside F2a's folders.
- `catalog/importRun.formatBytes` and `catalog/upload.formatMiB` deleted; importers (`ImportRunBody.vue`, `UploadPanel.vue`, `artifact.ts`, `upload.ts`) use the kit copies (identical output).
- New ast-grep rule `hand-built-identity-label` (+ rule test, README note, DEC-F2c-1); `lint:structure` runs it. `SpacecraftDetailScreen.vue` title converted to `craftLabel`.
- F2c entries removed from the F1 rule's `ignores` and `migration-baselines.json` (60 entries left, all F2a's); block and lists kept.
- Script: `cleanup/scripts/F2c/codemod.py` (whole node except the rule/test/README files).
## Visible output changes
- Negative counts print with U+2212 (kit `formatCount`) in `changes/api.ts showValue`, `changes/itemLines.ts valueText`; none expected in practice.
- `audit/export.ts` filename, `auth` dates, `sources/platform.ts` pass times: same output.
- Invitation "expired on" and "invited on" dates: same `MM-DD`.
## Out-of-scope edits
`now/attentionWords.ts`: import of `formatBytes` moved from `catalog/importRun.ts` to `@/ui` (F2a folder; one line). May conflict textually with F2a.
## Gate
`lint:structure`, `test:structure`, `vp lint`, `vp fmt --check`, `pnpm typecheck` exit 0; targeted tests green, none edited.
