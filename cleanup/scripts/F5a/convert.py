"""F5a: replace hand-written Load more footers with PagedMore / ApLoadMore.

`edit(path, marker, new)` finds the first line containing `marker`, walks back to the `<div` or
`<p` that opens its block, and replaces that whole element (to its closing tag at the same indent)
with `new`. Run from the repo root: python3 -I cleanup/scripts/F5a/convert.py
"""
import re, sys
ROOT = "frontend/apps/console/src/features/"
FOOT = 'class="border-t border-hairline px-4 py-2.5"'

def edit(path, marker, new, tag="div", prev=None):
    p = ROOT + path
    lines = open(p).read().split("\n")
    m = next((i for i, l in enumerate(lines) if marker in l), None)
    if m is None:
        sys.exit(f"{path}: marker not found: {marker}")
    i = next(k for k in range(m, -1, -1) if f"<{tag}" in lines[k])
    ind = re.match(r"\s*", lines[i]).group(0)
    j = next(k for k in range(i, len(lines)) if lines[k] == f"{ind}</{tag}>")
    lines[i:j + 1] = [ind + l if l else l for l in new.strip("\n").split("\n")]
    open(p, "w").write("\n".join(lines))

edit("stations/EphemerisMembers.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  {FOOT}
  :query="members"
  :shown="page.items.length"
  :has-more="page.next !== null"
  end-reason="No more spacecraft"
/>''')
edit("investigate/observations/ObservationsView.vue", 'class="flex flex-wrap items-center gap-3 px-4 py-3"', '''
<PagedMore
  class="px-4 py-3"
  :query="pages"
  :shown="value.items.length"
  :has-more="value.next !== null"
  end-reason="Every observation is shown"
/>''')
edit("contacts/history/HistoryScreen.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  {FOOT}
  :query="h.pages"
  :shown="h.rows.value.length"
  :total="total"
  :has-more="state.status === 'ready' && state.value.next !== null"
  end-reason="Every row is shown"
/>''')
edit("catalog/approval/RevisionSpacecraftPanel.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  {FOOT}
  :query="pages"
  :shown="page.items.length"
  :total="page.meta.total"
  :has-more="page.next !== null"
  end-reason="Every spacecraft is shown"
/>''')
edit("protocol/AnomaliesPanel.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  {FOOT}
  :query="pages"
  :shown="value.items.length"
  :has-more="value.next !== null"
  end-reason="Every anomaly is shown"
/>''')
edit("commands/request/NeedsYouPanel.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  v-if="page.next !== null || pages.moreError.value"
  {FOOT}
  :query="pages"
  :shown="page.items.length"
  :total="total"
  :has-more="page.next !== null"
  end-reason="Every target is shown"
/>''')
edit("commands/request/TargetsPanel.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  {FOOT}
  :query="pages"
  :shown="page.items.length"
  :total="page.meta.total"
  :has-more="page.next !== null"
  end-reason="Every target is shown"
/>''')
edit("commands/request/RequestLogList.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  v-if="page.next !== null || pages.moreError.value"
  {FOOT}
  :query="pages"
  :shown="page.items.length"
  :total="page.meta.total"
  noun="entries"
  label="Load older"
  :has-more="page.next !== null"
  end-reason="Every entry is shown"
/>''')
edit("account/NoticesPanel.vue", "flex flex-wrap items-center gap-3 border-t", f'''
<PagedMore
  {FOOT}
  :query="list"
  :shown="page.items.length"
  :has-more="page.next !== null"
  end-reason="No more notices"
/>''')

edit("commands/request/NamelessTargets.vue", 'v-if="page.next !== null || pages.moreError.value"', f'''
<PagedMore
  v-if="page.next !== null || pages.moreError.value"
  class="pt-1"
  :query="pages"
  :shown="page.items.length"
  :total="page.meta.total"
  :has-more="page.next !== null"
  end-reason="Every target is shown"
/>''')
# the alert after it is now inside the footer
p_ = ROOT + "commands/request/NamelessTargets.vue"
t = open(p_).read()
import re as _re
t, n = _re.subn(r"\n\s*<!-- It answers the person's own click: an alert, always mounted \(a11y B6\). -->\n\s*<span role=\"alert\".*?</span>", "", t, flags=_re.S)
assert n == 1
open(p_, "w").write(t)
edit("review/LostPanel.vue", "flex flex-wrap items-center gap-3 border-t", '''
<ApLoadMore
  class="border-t border-hairline px-4 py-2.5"
  :shown="rows.length"
  :total="total"
  noun="passes"
  :has-more="hasMore"
  :busy="loading"
  :error="failed ? '' : null"
  end-reason="Every pass is shown"
  @more="$emit('more')"
/>''')
edit("audit/AuditResults.vue", "flex items-center gap-3 border-t", '''
<ApLoadMore
  v-if="hasMore || failed || events.length > 0"
  class="border-t border-hairline px-4 py-2.5"
  :shown="events.length"
  noun="events"
  label="Load older"
  :has-more="hasMore"
  :busy="loading"
  :error="failed ? '' : null"
  end-reason="No older events"
  @more="$emit('older')"
/>''')

def sub(path, old, new, count=1):
    p = ROOT + path
    t = open(p).read()
    assert t.count(old) == count, (path, old, t.count(old))
    open(p, "w").write(t.replace(old, new))

# OrbitPagedFooter -> PagedMore
sub("spacecraft/orbit/ElementSetPanel.vue", '''<OrbitPagedFooter
                    :shown="page.items.length"
                    :has-more="page.next !== null"
                    :loading="history.moreBusy.value"
                    :error="history.moreError.value"
                    no-more="No older element sets"
                    @more="history.more"
                  />''', '''<PagedMore
                    :query="history"
                    :shown="page.items.length"
                    :has-more="page.next !== null"
                    end-reason="No older element sets"
                    class="border-t border-hairline px-4 py-2.5"
                  />''')
sub("spacecraft/orbit/PredictedPassesPanel.vue", '''<OrbitPagedFooter
                :shown="page.items.length"
                :has-more="page.next !== null"
                :loading="passes.moreBusy.value || passes.pending.value"
                :error="passes.moreError.value"
                no-more="No later predicted passes"
                @more="passes.more"
              />''', '''<PagedMore
                :query="passes"
                :shown="page.items.length"
                :has-more="page.next !== null"
                :waiting="passes.pending.value"
                end-reason="No later predicted passes"
                class="border-t border-hairline px-4 py-2.5"
              />''')
for f in ("ElementSetPanel", "PredictedPassesPanel"):
    sub(f"spacecraft/orbit/{f}.vue", 'import OrbitPagedFooter from "./OrbitPagedFooter.vue";\n', "")

def add_import(path, name):
    p = ROOT + path
    t = open(p).read()
    m = re.search(r'import \{([^}]*)\} from "@/ui";', t)
    assert m, path
    if re.search(rf"\b{name}\b", m.group(1)):
        return
    t = t[:m.start(1)] + m.group(1).rstrip().rstrip(",") + f", {name}" + (" " if m.group(1).endswith(" ") else "\n" if m.group(1).endswith("\n") else "") + t[m.end(1):]
    open(p, "w").write(t)

for f in ["stations/EphemerisMembers.vue", "investigate/observations/ObservationsView.vue",
          "contacts/history/HistoryScreen.vue", "catalog/approval/RevisionSpacecraftPanel.vue",
          "protocol/AnomaliesPanel.vue", "commands/request/NeedsYouPanel.vue",
          "commands/request/TargetsPanel.vue", "commands/request/RequestLogList.vue",
          "account/NoticesPanel.vue", "commands/request/NamelessTargets.vue",
          "spacecraft/orbit/ElementSetPanel.vue", "spacecraft/orbit/PredictedPassesPanel.vue"]:
    add_import(f, "PagedMore")
for f in ["review/LostPanel.vue", "audit/AuditResults.vue"]:
    add_import(f, "ApLoadMore")

# --- inline footers where the screen keeps its own count line above the list (no count here)
edit("alarms/AlarmsScreen.vue", 'v-if="value.next" class="border-t border-hairline px-4 py-2"', """
<PagedMore
  v-if="value.next"
  class="border-t border-hairline px-4 py-2"
  :query="tab === 'cleared' ? cleared : active"
  :has-more="true"
  :load="loadMore"
  noun="alarms"
/>""")
edit("spacecraft/SpacecraftListScreen.vue", 'v-if="value.next !== null"', """
<PagedMore
  v-if="value.next !== null"
  class="border-t border-hairline px-4 py-2"
  :query="directory"
  :has-more="true"
  :load="loadMore"
  noun="spacecraft"
/>""")
edit("commands/list/CommandsScreen.vue", 'v-if="value.next" class="flex flex-col gap-1', """
<PagedMore
  v-if="value.next"
  class="border-t border-hairline px-4 py-2"
  :query="groups"
  :has-more="true"
  :load="loadMore"
/>""")
edit("activations/ChangeGroupBlock.vue", 'v-if="shown && shown.next !== null"', """
<PagedMore
  v-if="shown && shown.next !== null"
  :query="names"
  :shown="shown.items.length"
  :total="group.count"
  :has-more="true"
/>""")
# PointsTab: the count line and the button were one footer
edit("investigate/points/PointsTab.vue", 'class="flex flex-wrap items-center gap-3"', """
<PagedMore
  :query="paged"
  :shown="rows.length"
  :total="meta?.counts.total ?? 0"
  noun="rows"
  note="worst first"
  :has-more="hasMore"
  end-reason="Every row is shown"
/>""")
for f in ["alarms/AlarmsScreen.vue", "spacecraft/SpacecraftListScreen.vue", "commands/list/CommandsScreen.vue",
          "activations/ChangeGroupBlock.vue", "investigate/points/PointsTab.vue"]:
    add_import(f, "PagedMore")

# AlarmsMore (booleans from a hand-rolled more) -> ApLoadMore
sub("investigate/SistersPanel.vue", """      <AlarmsMore
        v-if="partial"
        class="border-b border-hairline-faint px-4 py-2"
        :shown="partial.shown"
        :total="partial.total"
        :what="`${planeLabel.toLowerCase()} sisters in alarm`"
        :busy="pointAlarms.moreBusy.value"
        :failed="pointAlarms.moreError.value !== null"
        @more="pointAlarms.more()"
      />""", """      <PagedMore
        v-if="partial"
        class="border-b border-hairline-faint px-4 py-2"
        :query="pointAlarms"
        :shown="partial.shown"
        :total="partial.total"
        :has-more="true"
        :noun="`${planeLabel.toLowerCase()} sisters in alarm`"
      />""")
sub("investigate/SistersPanel.vue", 'import { AlarmsMore, type Alarm }', 'import { type Alarm }')
add_import("investigate/SistersPanel.vue", "PagedMore")
sub("investigate/AlarmTrendPanel.vue", """      <AlarmsMore
        v-if="partial"
        class="mb-3"
        :shown="partial.shown"
        :total="partial.total"
        :what="`active alarms on ${sc.name}`"
        :busy="more.busy"
        :failed="more.failed"
        @more="more.load"
      />""", """      <ApLoadMore
        v-if="partial"
        class="mb-3"
        :shown="partial.shown"
        :total="partial.total"
        :noun="`active alarms on ${sc.name}`"
        :has-more="true"
        :busy="more.busy"
        :error="more.failed ? '' : null"
        @more="more.load"
      />""")
sub("investigate/AlarmTrendPanel.vue", "  AlarmsMore,\n", "")
add_import("investigate/AlarmTrendPanel.vue", "ApLoadMore")
sub("alarms/index.ts", 'export { default as AlarmsMore } from "./AlarmsMore.vue";\n', "")
