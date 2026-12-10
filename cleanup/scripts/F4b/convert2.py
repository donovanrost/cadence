"""F4b step 2: hand-listed label sites -> kit identity helpers. Run from frontend/apps/console/src/features.
Each edit is (file, old, new); an edit that does not apply is reported and the run fails. Then imports are merged."""
import re, sys, os

E = []
def e(f, old, new): E.append((f, old, new))

# scheduling craftLabel(SpacecraftName|null) -> kit craftName
SCHED = ["DemandPanel.vue", "StationIssues.vue", "SubmitSheet.vue", "offer-clock.ts", "SelectedPanel.vue", "unconfirmed.ts"]
# wrappers removed in favour of the kit
e("activations/changesWords.ts", "craftName(g.spacecraft[0])", "craftName(g.spacecraft[0].name)")
e("activations/changesWords.ts", "g.spacecraft.map(craftName)", "g.spacecraft.map((s) => craftName(s.name))")
e("activations/changesWords.ts", "import { changeFields, craftInSentence, craftName } from", "import { changeFields, craftInSentence } from")
e("activations/ChangeGroupBlock.vue", "{{ craftName(craft) }}", "{{ craftName(craft.name) }}")
e("activations/ChangeGroupBlock.vue", "  craftName,\n  fetchGroupNames,", "  fetchGroupNames,")
e("activations/configurationChanges.ts", '''/** A craft's name, or "Unknown spacecraft" when the server couldn't name it (U25: never the id). */\nexport const craftName = (s: Readonly<{ name: string | null }>) => craftName(s.name);\n''', "")
e("activations/configurationChanges.ts", "Read through craftName, never", "Read through the kit's craftName, never")
e("catalog/revisionSpacecraft.ts", '''\n/** A craft's name; U25: one with no name is "Unknown spacecraft", never its id. */\nexport const craftName = (row: RevisionSpacecraft) => craftName(row.name);\n''', "")
e("catalog/revisionSpacecraft.ts", 'import { craftName } from "@/ui";\n', "")
e("catalog/approval/RevisionSpacecraftPanel.vue", "{{ craftName(row) }}", "{{ craftName(row.name) }}")
e("catalog/revisionSpacecraft.test.ts", 'craftName(read({ name: " " }))', 'craftName(read({ name: " " }).name)')
e("profiles/overrides.ts", '''export const overrideCraft = (o: ProfileOverride) => craftName(o.spacecraft.name);\n''', "")
e("profiles/overrides.ts", "${overrideCraft(o)} already", "${craftName(o.spacecraft.name)} already")
e("profiles/OverridesList.vue", "import { overrideCraft, overrideOp,", "import { overrideOp,")
for o in ["summary: `${overrideCraft(o)}", "for ${overrideCraft(o)}.", ">{{ overrideCraft(o) }}<"]:
    e("profiles/OverridesList.vue", o, o.replace("overrideCraft(o)", "craftName(o.spacecraft.name)"))
e("protocol/words.ts", '''/** 'EARENDIL-014 (SCID 21)'; an unresolved part is dropped, never replaced by an id (U25). */
export function craftName(c: AnomalyCraft | null): string {
  if (c === null) return "No spacecraft";
  if (c.name && c.scid !== null) return `${c.name} (SCID ${c.scid})`;
  if (c.name) return c.name;
  return c.scid !== null ? `SCID ${c.scid}` : "A spacecraft Cadence can't name";
}''', '''/** 'EARENDIL-014 · SCID 21'; an unresolved part is dropped, never replaced by an id (U25). */
export function anomalyCraft(c: AnomalyCraft | null): string {
  if (c === null) return "No spacecraft";
  if (!c.name?.trim() && c.scid === null) return "A spacecraft Cadence can't name";
  return craftLabel(c);
}''')
e("protocol/words.ts", "f.spacecraft.map(craftName)", "f.spacecraft.map(anomalyCraft)")
e("protocol/words.ts", "craftName(first?.spacecraft ?? null)", "anomalyCraft(first?.spacecraft ?? null)")
e("protocol/AnomaliesPanel.vue", "causeWords, craftName, detailWords", "anomalyCraft, causeWords, detailWords")
e("protocol/AnomaliesPanel.vue", "craftName(row.spacecraft)", "anomalyCraft(row.spacecraft)")
e("protocol/protocol.test.ts", "  craftName,\n", "  anomalyCraft,\n")
e("protocol/protocol.test.ts", "craftName(odd.spacecraft)", "anomalyCraft(odd.spacecraft)")
e("protocol/protocol.test.ts", 'expect(craftName(craft(21, "EARENDIL-014"))).toBe("EARENDIL-014 (SCID 21)")', 'expect(anomalyCraft(craft(21, "EARENDIL-014"))).toBe("EARENDIL-014 · SCID 21")')
e("protocol/protocol.test.ts", 'expect(craftName({ id, name: null, scid: scid(9) })).toBe("SCID 9")', 'expect(anomalyCraft({ id, name: null, scid: scid(9) })).toBe("Unknown spacecraft · SCID 9")')
e("protocol/protocol.test.ts", "expect(craftName({ id, name: \"EARENDIL-009\"", "expect(anomalyCraft({ id, name: \"EARENDIL-009\"")
e("protocol/protocol.test.ts", "expect(craftName({ id, name: null, scid: null }))", "expect(anomalyCraft({ id, name: null, scid: null }))")
e("protocol/ProtocolScreen.vue", "label: sc.scid === null ? sc.name : `${sc.name} (SCID ${sc.scid})`,", "label: craftLabel(sc),")
# label templates
e("investigate/telemetry/TelemetryTab.vue", "const craftLabel = computed(() => `${props.sc.name} (SCID ${props.sc.scid})`);", "const originLabel = computed(() => craftLabel(props.sc));")
e("investigate/telemetry/TelemetryTab.vue", ':craft="craftLabel"', ':craft="originLabel"')
e("investigate/telemetry/TelemetryTab.vue", "'EARENDIL-014 (SCID 21)'", "'EARENDIL-014 · SCID 21'")
e("scheduling/DraftGantt.vue", "? sc.scid === null\n        ? sc.name\n        : `${sc.name} (SCID ${sc.scid})`\n      :", "? craftLabel(sc)\n      :")
e("investigate/sample/words.ts", "craft ?? (o.scid === null ? null : `SCID ${o.scid}`)", "craft ?? scidLabel(o.scid)")
e("investigate/sample/words.ts", "o.scid === null ? null : `SCID ${o.scid}`,", "scidLabel(o.scid),")
e("now/relayRefusal.ts", "one ? `${one.name} (SCID ${one.scid})` :", "one ? craftLabel(one) :")
e("catalog/RolloutCanary.vue", "label: s.scid === null ? s.name : `${s.name} · SCID ${s.scid}`", "label: craftLabel(s)")
e("contacts/BookPassSheet.vue", "label: `${sc.name} · SCID ${sc.scid}`", "label: craftLabel(sc)")
e("commands/compose/TargetsPanel.vue", "label: `${sc.name} · SCID ${sc.scid}`", "label: craftLabel(sc)")
e("commands/compose/TargetsPanel.vue", "label: `Plane ${String(p).padStart(2, '0')}`", "label: planeWord(p)")
e("commands/compose/targets.ts", "`plane ${String(q.plane).padStart(2, \"0\")}`", "planeWord(q.plane).toLowerCase()")
e("fleet/filters.ts", "`plane ${String(filter.plane).padStart(2, \"0\")}`", "planeWord(filter.plane).toLowerCase()")
e("palette/results.ts", "`plane ${String(sc.plane).padStart(2, \"0\")}`", "planeWord(sc.plane).toLowerCase()")
e("palette/results.ts", "hint: `SCID ${sc.scid}`", "hint: scidLabel(sc.scid)")
e("palette/mobile.ts", "`SCID ${sc.scid}`,", "scidLabel(sc.scid),")
e("palette/mobile.ts", "sc.plane === null ? null : `P${String(sc.plane).padStart(2, \"0\")}`,", "planeCode(sc.plane),")
e("fleet/FleetMatrix.vue", "`SCID ${sc.scid}`, fleetStateWord", "scidLabel(sc.scid), fleetStateWord")
e("fleet/FleetRowList.vue", "`SCID ${sc.scid}`,", "scidLabel(sc.scid),")
e("fleet/FleetRowList.vue", "sc.plane === null ? null : `P${pad(sc.plane)}${sc.slot === null ? \"\" : ` · ${pad(sc.slot)}`}`,", "planeSlotLabel(sc),")
e("fleet/FleetTable.vue", "sc.plane === null\n    ? \"—\"\n    : `P${String(sc.plane).padStart(2, \"0\")}${sc.slot === null ? \"\" : ` · ${String(sc.slot).padStart(2, \"0\")}`}`;", "planeSlotLabel(sc) ?? \"—\";")
e("fleet/matrix.ts", "label: `P${String(plane).padStart(2, \"0\")}`", "label: planeCode(plane)")
e("investigate/SpacecraftHeader.vue", "label: `Plane ${String(props.sc.plane).padStart(2, \"0\")}`", "label: planeWord(props.sc.plane)")
e("investigate/SpacecraftHeader.vue", "value: `P${String(sc.plane).padStart(2, \"0\")}${sc.slot === null ? \"\" : ` · slot ${String(sc.slot).padStart(2, \"0\")}`}`", "value: planeSlotLabel(sc) ?? \"\"")
e("investigate/configuration/ConfigurationTab.vue", "value: `P${String(c.spacecraft.plane).padStart(2, \"0\")}${c.spacecraft.slot === null ? \"\" : ` · slot ${String(c.spacecraft.slot).padStart(2, \"0\")}`}`", "value: planeSlotLabel(c.spacecraft) ?? \"\"")
e("investigate/SistersPanel.vue", "props.sc.plane === null ? \"Plane\" : `Plane ${String(props.sc.plane).padStart(2, \"0\")}`", "planeWord(props.sc.plane) ?? \"Plane\"")
e("mobile/MobileAlarmScreen.vue", "const plane = `P${String(me.plane).padStart(2, \"0\")}`;", "const plane = planeCode(me.plane);")
e("changes/holds.ts", "const id = scid == null ? \"this SCID\" : `SCID ${scid}`;", "const id = scidLabel(scid) ?? \"this SCID\";")
e("changes/holds.ts", "name: i.entity_name ?? \"Unknown spacecraft\"", "name: craftName(i.entity_name)")
e("alarms/filters.ts", "return scid === null ? \"Spacecraft\" : `SCID ${scid}`;", "return scidLabel(scid) ?? \"Spacecraft\";")
e("alarms/filters.ts", "return scid === null ? \"Unknown spacecraft\" : `Unknown spacecraft · SCID ${scid}`;", "return craftLabel({ name: null, scid });")
e("telemetry/PointsPanel.vue", "?.name ?? `SCID ${scid}`", "?.name ?? craftLabel({ scid })")
e("scheduling/BookingIssues.vue", "nameOf(row.spacecraftId)?.name ?? row.spacecraftId ?? \"Unknown spacecraft\"", "craftName(nameOf(row.spacecraftId)?.name)")
e("replan/ChangesPanel.vue", "props.nameOf(id)?.name ?? id ?? \"Unknown spacecraft\"", "craftName(props.nameOf(id)?.name)")
e("now/withdrawnComposition.ts", "const who = named ?? \"Unknown spacecraft\";", "const who = craftName(named);")
for r in ["commands/groups/words.ts", "commands/request/yourGo.ts", "commands/request/UplinkView.vue", "commands/request/ApproveView.vue"]:
    pass
e("commands/groups/words.ts", "targets.find((t) => t.spacecraft_id === id)?.name ?? \"Unknown spacecraft\"", "craftName(targets.find((t) => t.spacecraft_id === id)?.name)")
e("commands/request/UplinkView.vue", "group.targets.find((t) => t.spacecraft_id === id)?.name ?? 'Unknown spacecraft'", "craftName(group.targets.find((t) => t.spacecraft_id === id)?.name)")
e("commands/request/yourGo.ts", "group.targets.find((t) => t.spacecraft_id === id)?.name ?? \"Unknown spacecraft\";", "craftName(group.targets.find((t) => t.spacecraft_id === id)?.name);")
e("commands/request/ApproveView.vue", "return t?.name ? `${t.name}${t.scid === null ? \"\" : ` (SCID ${t.scid})`}` : \"Unknown spacecraft\";", "return craftLabel(t ?? {});")
e("commands/request/ApproveView.vue", "known.value.get(id)?.name ?? \"Unknown spacecraft\"", "craftName(known.value.get(id)?.name)")
e("commands/compose/useComposeRequest.ts", "    const sc = fleet.value.find((r) => r.id === id);\n    if (sc) return `${sc.name} (SCID ${sc.scid})`;\n    const t = preflight.current.value?.targets.find((r) => r.spacecraft_id === id);\n    if (!t?.name) return \"Unknown spacecraft\";\n    return t.scid === null ? t.name : `${t.name} (SCID ${t.scid})`;", "    const sc = fleet.value.find((r) => r.id === id);\n    if (sc) return craftLabel(sc);\n    return craftLabel(preflight.current.value?.targets.find((r) => r.spacecraft_id === id) ?? {});")

def match_paren(s, i):
    d = 0
    for j in range(i, len(s)):
        if s[j] == "(": d += 1
        elif s[j] == ")":
            d -= 1
            if d == 0: return j
    raise ValueError

def add_import(s, names):
    need = [n for n in names if not re.search(r'\b%s\b[^;]*from "@/ui"' % n, s)]
    if not need: return s
    m = re.search(r'import (?!type)\{([^}]*)\} from "@/ui";', s)
    if m:
        cur = [x.strip() for x in m.group(1).split(",") if x.strip()]
        return s.replace(m.group(0), 'import { %s } from "@/ui";' % ", ".join(cur + need), 1)
    line = 'import { %s } from "@/ui";\n' % ", ".join(need)
    if "<script" in s: return re.sub(r'(<script[^>]*>\n)', lambda m: m.group(1) + line, s, 1)
    return line + s

files = {}
def get(f):
    if f not in files: files[f] = open(f).read()
    return files[f]
bad = 0
for f, old, new in E:
    s = get(f)
    if old not in s:
        print("MISS", f, old[:60]); bad += 1; continue
    files[f] = s.replace(old, new)
for f in SCHED:
    s = get("scheduling/" + f)
    while "craftLabel(" in re.sub(r'import[^;]*;', '', s):
        i = [m.start() for m in re.finditer(r'(?<![\w.])craftLabel\(', s) if not s[:m.start()].rstrip().endswith("import {")]
        if not i: break
        i = i[0]; j = match_paren(s, i + len("craftLabel"))
        s = s[:i] + "craftName(" + s[i+len("craftLabel("):j] + "?.name)" + s[j+1:]
    s = re.sub(r'import \{ craftLabel, type SpacecraftName \} from "./names.ts";', 'import type { SpacecraftName } from "./names.ts";', s)
    files["scheduling/" + f] = s
s = get("scheduling/names.ts")
a = s.index("/**\n * #237 (U25)"); b = s.index("/** `FRI 24 OCT`")
files["scheduling/names.ts"] = s[:a] + s[b:]
if bad: sys.exit(1)

USE = {"craftName": r'\bcraftName\(', "craftLabel": r'\bcraftLabel\(', "scidLabel": r'\bscidLabel\(', "planeCode": r'\bplaneCode\(', "planeWord": r'\bplaneWord\(', "planeSlotLabel": r'\bplaneSlotLabel\('}
for f, s in files.items():
    if f.endswith(".test.ts") and "identity" not in f and "protocol" not in f and "revisionSpacecraft" not in f: pass
    need = [n for n, r in USE.items() if re.search(r, s) and not re.search(r'(function|const) %s\b' % n, s)]
    # a name defined elsewhere in the file (a local helper) is skipped above
    if need and not f.startswith("scheduling/craft-label"):
        s = add_import(s, need)
    open(f, "w").write(s)
os.system("git rm -q -f scheduling/craft-label.test.ts")
