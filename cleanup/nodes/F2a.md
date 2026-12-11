# F2a Time-format codemod, batch A
Status: DONE
## What changed
- Converted `now`, `contacts`, `scheduling`, `replan`, `planning`, `review` (`resolutions` had no offenders) to the F1 formatters; deleted the local `hhmm`/`short`/`shortWhen`/`when`/`at`/`md` copies.
- Removed the batch's 60 files from the F1 rule's `ignores` and from `migration-baselines.json` (60 lines each, order kept).
- Scripts: `cleanup/scripts/F2a/codemod.py` (regular shapes + imports), `unignore.py` (baseline lines). Irregular sites were hand-edited (see DEC-F2a-1): contacts/{findingRows,windowMoves,singleBookings,history/words,ReleasePass.vue,SelectedPassPanel.vue,AttentionBlock.vue,contactEnd,handStarted}, now/{stationMeta,resolved,settlement,attentionWords}, planning/{supersedes,decided,requirements}, replan/{windowMeta,covered,sources,useReplan,ReplanScreen.vue}, review/{DailyPanel.vue,format}, scheduling/{names,day-strip,focus-day,plan-history,lifecycle,unconfirmed,DraftGantt.vue,SelectedPanel.vue,SubmitSheet.vue,PlanStatePanel.vue,PlanHistorySheet.vue,StationIssues.vue,AlternativesList.vue}.
## Gate
`cleanup/gate frontend`: GREEN.
## Test changes
- `contacts/singleBookings.test.ts`: `Expires T−14:32` -> `Expires T−00:14:32` (DEC-F1-2).
- `scheduling/unconfirmed.test.ts`: removed the `shortWhen` describe (function deleted).
## Out-of-scope edits
None.
