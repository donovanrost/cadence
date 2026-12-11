#!/usr/bin/env python3 -I
"""F2b: replace hand-rolled time formatting in alarms, commands, investigate, telemetry, timeline,
dashboards with the @/ui formatters. Run from the repo root; idempotent (a second run finds nothing)."""
import re, sys
from pathlib import Path

F = Path("frontend/apps/console/src/features")
ISO_TODAY = "{a}.slice(0, 10) === {b}.toISOString().slice(0, 10)"

def ensure_import(src, names):
    m = re.search(r'import \{([^}]*)\} from "@/ui";', src)
    if not m or m.group(0).startswith("import type"):
        return f'import {{ {", ".join(sorted(names))} }} from "@/ui";\n' + src
    have = [n.strip() for n in m.group(1).split(",") if n.strip()]
    for n in names:
        if n not in have:
            have.append(n)
    return src[: m.start()] + 'import { ' + ", ".join(have) + ' } from "@/ui";' + src[m.end():]

def sub(src, old, new, path, count=None):
    if old not in src:
        sys.exit(f"{path}: missing {old!r}")
    return src.replace(old, new)

EDITS = {
 "alarms/episodeText.ts": (["isSameUtcDay", "formatHourMinute"], [
   ("at.slice(0, 10) === now.toISOString().slice(0, 10)", "isSameUtcDay(at, now)"),
   ("formatClock(new Date(episode.acknowledged_at)).slice(0, 5)}Z", "formatHourMinute(episode.acknowledged_at)}"),
 ]),
 "alarms/list.ts": (["formatWhen"], [
   ("  const today = iso.slice(0, 10) === now.toISOString().slice(0, 10);\n  const when = `${today ? \"\" : `${iso.slice(5, 10)} `}${iso.slice(11, 16)}Z`;\n",
    "  const when = formatWhen(iso, now);\n"),
 ]),
 "commands/compose/useComposeDraft.ts": (["formatWhen"], [
   ("  const d = new Date(at);\n  return d.toISOString().slice(0, 10) === now.toISOString().slice(0, 10)\n    ? `${formatClock(d).slice(0, 5)}Z`\n    : formatShort(d);\n",
    "  return formatWhen(at, now);\n"),
 ]),
 "commands/groups/release.ts": (["formatWhen"], [
   ("const hhmm = (iso: string) => `${iso.slice(11, 16)}Z`;\n/** §4 short form: \"03:10Z\" today, \"11-12 03:10Z\" otherwise. */\nconst shortAt = (iso: string, now: Date) =>\n  `${iso.slice(0, 10) === now.toISOString().slice(0, 10) ? \"\" : `${iso.slice(5, 10)} `}${hhmm(iso)}`;\n\n", ""),
   ("shortAt(", "formatWhen("),
 ]),
 "commands/groups/words.ts": (["formatWhen"], [
   ("\n/** §4 short form: '04:00Z' today, '11-15 04:00Z' otherwise. */\nexport const shortWhen = (iso: string, now: Date) =>\n  `${iso.slice(0, 10) === now.toISOString().slice(0, 10) ? \"\" : `${iso.slice(5, 10)} `}${iso.slice(11, 16)}Z`;\n", ""),
   ("shortWhen(", "formatWhen("),
 ]),
 "commands/groups/expiry.ts": (["formatWhen"], [
   ("import { memberStageWord, shortWhen } from", "import { memberStageWord } from"),
   ("shortWhen(", "formatWhen("),
 ]),
 "commands/request/decision.ts": (["formatWhen"], [
   ("  const today = iso.slice(0, 10) === now.toISOString().slice(0, 10);\n  return ` at ${today ? \"\" : `${iso.slice(5, 10)} `}${iso.slice(11, 16)}Z`;",
    "  return ` at ${formatWhen(iso, now)}`;"),
 ]),
 "dashboards/chart/chart-annotation-tooltip.ts": (["formatAbsolute"], [
   ("    return new Date(timestampMs).toLocaleString(undefined, {\n      year: \"numeric\",\n      month: \"short\",\n      day: \"2-digit\",\n      hour: \"2-digit\",\n      minute: \"2-digit\",\n      second: \"2-digit\",\n    });",
    "    return formatAbsolute(timestampMs);"),
 ]),
 "dashboards/chart/chart-events.ts": (["formatHourMinute"], [
   ("const clock = (ms: number | undefined) =>\n  ms ? `${new Date(ms).toISOString().slice(11, 16)}Z` : \"\";", "const clock = (ms: number | undefined) => (ms ? formatHourMinute(ms) : \"\");"),
 ]),
 "dashboards/chart/chart-limits.ts": (["formatHourMinute"], [
   ("m?.timestamp_ms ? `${new Date(m.timestamp_ms).toISOString().slice(11, 16)}Z` : \"\"", "m?.timestamp_ms ? formatHourMinute(m.timestamp_ms) : \"\""),
   ("`Limits changed ${new Date(marker.starts_at_ms).toISOString().slice(11, 16)}Z`", "`Limits changed ${formatHourMinute(marker.starts_at_ms)}`"),
 ]),
 "dashboards/editor/source-warnings.ts": (["formatWhen"], [
   ("  const at = new Date(observedAt);\n  const today = at.toISOString().slice(0, 10) === now.toISOString().slice(0, 10);\n  return ` when checked at ${today ? formatHourMinute(at) : formatShort(at)}`;",
    "  return ` when checked at ${formatWhen(observedAt, now)}`;"),
   ("import { formatHourMinute, formatShort } from", "import {} from"),
 ]),
 "investigate/AlarmTrendPanel.vue": (["isSameUtcDay"], [
   ("at.slice(0, 10) === new Date().toISOString().slice(0, 10)", "isSameUtcDay(at, new Date())"),
 ]),
 "investigate/configuration/ConfigurationTab.vue": (["formatShort"], [
   ("const at = (iso: string) => `${iso.slice(5, 10)} ${iso.slice(11, 16)}Z`;\n", ""),
   ("{{ at(", "{{ formatShort("), ("${at(", "${formatShort("),
 ]),
 "investigate/history/api.ts": ([], [
   ("const hhmm = (iso: string) => `${iso.slice(5, 10)} ${iso.slice(11, 16)}Z`;\nexport const shortTime = hhmm;\n\n", ""),
 ]),
 "investigate/history/HistoryTab.vue": (["formatShort"], [
   ("  shortTime,\n", ""),
   ("shortTime(new Date(p.t).toISOString())", "formatShort(p.t)"), ("shortTime(", "formatShort("),
 ]),
 "investigate/history/OccurrencesTable.vue": (["formatShort"], [
   ("howItEnded, shortTime, valueWords", "howItEnded, valueWords"), ("shortTime(", "formatShort("),
 ]),
 "investigate/model.ts": (["isSameUtcDay", "formatShort", "formatHourMinute"], [
   ("  const days = from.slice(0, 10) !== to.slice(0, 10);\n  const at = (iso: string) => `${days ? `${iso.slice(5, 10)} ` : \"\"}${iso.slice(11, 16)}Z`;",
    "  const at = isSameUtcDay(from, to) ? formatHourMinute : formatShort;"),
 ]),
 "investigate/passes/PassesTab.vue": (["formatWhen", "formatHourMinute"], [
   ("const t = (iso: string) => `${iso.slice(11, 16)}Z`;\nconst short = (iso: string) =>\n  `${iso.slice(0, 10) === now.value.toISOString().slice(0, 10) ? \"\" : `${iso.slice(5, 10)} `}${t(iso)}`;\n",
    "const short = (iso: string) => formatWhen(iso, now.value);\n"),
   ("${t(", "${formatHourMinute("), ("? t(", "? formatHourMinute("),
 ]),
 "investigate/passes/api.ts": (["formatIsoDay"], [
   ("r.planned_aos.slice(0, 10)", "formatIsoDay(r.planned_aos)"),
 ]),
 "investigate/sample/words.ts": (["formatClockMillis", "formatIsoDay", "formatMonthDay"], [
   ("const pad = (n: number, w = 2) => String(n).padStart(w, \"0\");\n", ""),
   ("  const clock = `${pad(t.getUTCHours())}:${pad(t.getUTCMinutes())}:${pad(t.getUTCSeconds())}.${pad(t.getUTCMilliseconds(), 3)}Z`;\n  const day = t.toISOString().slice(0, 10);\n  return day === today ? clock : `${day.slice(5)} ${clock}`;",
    "  const clock = formatClockMillis(t);\n  return formatIsoDay(t) === today ? clock : `${formatMonthDay(t)} ${clock}`;"),
 ]),
 "investigate/telemetry/PointPlot.vue": (["formatWhen"], [
   ("const edge = (t: number) => {\n  const iso = new Date(t).toISOString();\n  const today = iso.slice(0, 10) === new Date().toISOString().slice(0, 10);\n  return `${today ? \"\" : `${iso.slice(5, 10)} `}${iso.slice(11, 16)}Z`;\n};",
    "const edge = (t: number) => formatWhen(t, new Date());"),
 ]),
 "investigate/telemetry/TelemetryTab.vue": (["formatIsoDay"], [
   ("now.value.toISOString().slice(0, 10)", "formatIsoDay(now.value)"),
 ]),
 "investigate/telemetry/ValuesPanel.vue": (["formatClock", "formatMonthDay"], [
   ('{{ new Date(row.t).toISOString().slice(5, 19).replace("T", " ") }}Z', '{{ formatMonthDay(row.t) }} {{ formatClock(row.t) }}Z'),
 ]),
 "investigate/uplink/api.ts": (["formatWhen"], [
   ("const hhmm = (iso: string) => `${iso.slice(11, 16)}Z`;\n/** §4 short form: \"03:00Z\" today, \"11-12 03:00Z\" otherwise. */\nexport const shortAt = (iso: string, now: Date) =>\n  `${iso.slice(0, 10) === now.toISOString().slice(0, 10) ? \"\" : `${iso.slice(5, 10)} `}${hhmm(iso)}`;\n\n", ""),
   ("shortAt(", "formatWhen("),
 ]),
 "investigate/uplink/UplinkTab.vue": (["formatWhen"], [
   ("  shortAt,\n", ""), ("shortAt(", "formatWhen("),
 ]),
 "telemetry/plot.ts": (["isSameUtcDay", "formatShort", "formatHourMinute"], [
   ("  const iso = (t: number) => new Date(t).toISOString();\n  const days = iso(from).slice(0, 10) !== iso(end).slice(0, 10);\n  const at = (t: number) => `${days ? `${iso(t).slice(5, 10)} ` : \"\"}${iso(t).slice(11, 16)}Z`;\n  const endTime = `${iso(end).slice(11, 16)}Z`;\n",
    "  const days = !isSameUtcDay(from, end);\n  const at = days ? formatShort : formatHourMinute;\n  const endTime = formatHourMinute(end);\n"),
 ]),
 "telemetry/window.ts": (["formatAbsolute"], [
   ("  const iso = (t: number) => new Date(t).toISOString().slice(0, 16).replace(\"T\", \" \");\n  return `${iso(sel.from)} – ${iso(sel.to)}Z`;", "  return `${formatAbsolute(sel.from)} – ${formatAbsolute(sel.to)}`;"),
 ]),
 "timeline/TimelineScreen.vue": (["formatWhen"], [
   ("const short = (iso: string) => {\n  const today = iso.slice(0, 10) === new Date().toISOString().slice(0, 10);\n  return `${today ? \"\" : `${iso.slice(5, 10)} `}${iso.slice(11, 16)}Z`;\n};",
    "const short = (iso: string) => formatWhen(iso, new Date());"),
 ]),
 "timeline/eventDetail.ts": (["formatClock", "formatMonthDay"], [
   ("`Occurred ${at.slice(5, 10)} ${at.slice(11, 19)}Z`", "`Occurred ${formatMonthDay(at)} ${formatClock(at)}Z`"),
 ]),
 "timeline/model.ts": (["formatIsoDay", "formatShort"], [
   ("${r.event.at.slice(0, 16)}`", "${formatShort(r.event.at)}`"),
   ("`${event.at.slice(0, 10)} ${event.at.slice(11, 13)}:00Z`", "`${formatIsoDay(event.at)} ${formatHourMinute(event.at).slice(0, 2)}:00Z`"),
 ]),
}

for rel, (names, edits) in EDITS.items():
    p = F / rel
    src = p.read_text()
    for old, new in edits:
        src = sub(src, old, new, rel)
    names = [n for n in names if re.search(rf"\b{n}\b", src.replace('from "@/ui"', ""))]
    if names:
        src = ensure_import(src, names)
    p.write_text(src)
print("ok")
