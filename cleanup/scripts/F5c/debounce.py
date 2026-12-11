import re,sys
B="frontend/apps/console/src/"
def edit(path, subs, addimport=True, dropdispose=True):
    p=B+path; s=open(p).read()
    for old,new in subs:
        assert old in s,(path,old); s=s.replace(old,new,1)
    imp='import { useDebounce } from "@/debounce.ts";\n'
    if addimport:
        if path.endswith(".vue"):
            s=s.replace('<script setup lang="ts">\n','<script setup lang="ts">\n'+imp,1)
        else:
            s=imp+s
    open(p,"w").write(s)

DISPOSE=lambda t:"onScopeDispose(() => {\n  if (timer !== null) clearTimeout(timer);\n});\n"
def simple(path, ms, target, var="v", watched="q"):
    pass

edit("features/catalog/useRolloutDryRun.ts",[
("  let timer: ReturnType<typeof setTimeout> | undefined;\n","  const debounce = useDebounce(400);\n"),
("      clearTimeout(timer);\n      controller?.abort();\n","      debounce.cancel();\n      controller?.abort();\n"),
("      timer = setTimeout(() => void run(current), 400);","      debounce.run(() => void run(current));"),
("    clearTimeout(timer);\n    controller?.abort();\n  });","    controller?.abort();\n  });"),
])
edit("features/dashboards/directory/DirectoryToolbar.vue",[
("let timer: ReturnType<typeof setTimeout> | undefined;\nwatch(q, (value) => {\n  clearTimeout(timer);\n  timer = setTimeout(() => emit(\"set\", { q: value.trim() || null }), 300);\n});",
 "const debounce = useDebounce(300);\nwatch(q, (value) => {\n  debounce.run(() => emit(\"set\", { q: value.trim() || null }));\n});")])
edit("features/dashboards/library/LibraryPicker.vue",[
("let timer: ReturnType<typeof setTimeout> | null = null;\nwatch(text, (v) => {\n  if (timer !== null) clearTimeout(timer);\n  timer = setTimeout(() => (q.value = v.trim()), 150);\n});\nonScopeDispose(() => {\n  if (timer !== null) clearTimeout(timer);\n});\n",
 "const debounce = useDebounce(150);\nwatch(text, (v) => {\n  debounce.run(() => (q.value = v.trim()));\n});\n")])
edit("features/investigate/AddPointSearch.vue",[
("let timer: ReturnType<typeof setTimeout> | null = null;\nwatch(q, (v) => {\n  if (timer !== null) clearTimeout(timer);\n  timer = setTimeout(() => (term.value = v.trim()), 150);\n});\nonScopeDispose(() => {\n  if (timer !== null) clearTimeout(timer);\n});\n",
 "const debounce = useDebounce(150);\nwatch(q, (v) => {\n  debounce.run(() => (term.value = v.trim()));\n});\n")])
edit("features/commands/compose/CatalogSearch.vue",[
("let timer: ReturnType<typeof setTimeout> | null = null;\nwatch(q, (v) => {\n  if (timer !== null) clearTimeout(timer);\n  timer = setTimeout(() => (term.value = v.trim()), 120);\n});\nonScopeDispose(() => {\n  if (timer !== null) clearTimeout(timer);\n});\n",
 "const debounce = useDebounce(120);\nwatch(q, (v) => {\n  debounce.run(() => (term.value = v.trim()));\n});\n")])
edit("features/telemetry/PointsPanel.vue",[
("let timer: ReturnType<typeof setTimeout> | null = null;\nwatch(q, (value) => {\n  if (timer !== null) clearTimeout(timer);\n  timer = setTimeout(() => {\n    term.value = value.trim();\n  }, 120);\n});\nonScopeDispose(() => {\n  if (timer !== null) clearTimeout(timer);\n});\n",
 "const debounce = useDebounce(120);\nwatch(q, (value) => {\n  debounce.run(() => {\n    term.value = value.trim();\n  });\n});\n")])
edit("features/commands/list/CommandFilters.vue",[
("let timer: ReturnType<typeof setTimeout> | null = null;\nwatch(text, (t) => {\n  if (timer) clearTimeout(timer);\n  if (qProblem(t)) return;\n  timer = setTimeout(() => emit(\"q\", t.trim() || null), 300);\n});",
 "const debounce = useDebounce(300);\nwatch(text, (t) => {\n  debounce.cancel();\n  if (qProblem(t)) return;\n  debounce.run(() => emit(\"q\", t.trim() || null));\n});")])
