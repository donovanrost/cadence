import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import {
  formatAbsolute,
  formatBytes,
  formatClock,
  formatClockMillis,
  formatCount,
  formatCountdown,
  formatDayMonth,
  formatDayTime,
  formatDuration,
  formatHourMinute,
  formatHourMinuteRange,
  formatIsoDay,
  formatMiB,
  formatMinuteSecond,
  formatMonthDay,
  formatShort,
  formatSpan,
  formatWeekdayDay,
  formatWeekdayDayMonth,
  formatWhen,
  isSameUtcDay,
  initials,
  NOT_KNOWN,
  plural,
} from "./format.ts";

const at = new Date("2026-10-23T02:41:17Z");

describe("format", () => {
  it("formats absolute UTC with Z", () => {
    expect(formatAbsolute(at)).toBe("2026-10-23 02:41:17Z");
  });

  it("uses U+2212 for countdowns and + for elapsed", () => {
    expect(formatCountdown(new Date("2026-10-23T02:45:29Z"), at)).toBe("T−00:04:12");
    expect(formatCountdown(new Date("2026-10-23T02:34:36Z"), at)).toBe("T+00:06:41");
    // §4: past a day, days then a clock that never exceeds 23 h (qa saw T−99:28:39).
    expect(
      formatCountdown(new Date(at.getTime() + (4 * 86_400 + 3 * 3600 + 28 * 60 + 39) * 1000), at),
    ).toBe("T−4d 03:28:39");
  });

  it("formats durations, counts and plurals", () => {
    expect(formatDuration(552)).toBe("9m 12s");
    expect(formatDuration(20_400)).toBe("5h 40m");
    expect(formatCount(-4812)).toBe("−4,812");
    expect(plural(1, "target")).toBe("1 target");
    expect(plural(2, "target")).toBe("2 targets");
  });

  it("derives initials", () => {
    expect(initials("Donovan Rost")).toBe("DR");
    expect(initials("admin@example.com")).toBe("AD");
  });

  it("takes a Date, an ISO string or epoch milliseconds, and shows UTC", () => {
    const iso = "2026-10-23T02:41:17Z";
    for (const when of [at, iso, at.getTime()]) {
      expect(formatHourMinute(when)).toBe("02:41Z");
      expect(formatClock(when)).toBe("02:41:17");
      expect(formatShort(when)).toBe("10-23 02:41Z");
      expect(formatDayTime(when)).toBe("10-23 02:41:17Z");
    }
    // An offset is converted to UTC, not copied.
    expect(formatHourMinute("2026-10-23T04:41:17+02:00")).toBe("02:41Z");
    expect(formatCountdown("2026-10-23T02:45:29Z", iso)).toBe("T−00:04:12");
  });

  it("names the UTC day, month-day and same-day test", () => {
    expect(formatIsoDay("2026-10-23T23:59:59Z")).toBe("2026-10-23");
    expect(formatIsoDay("2026-10-23")).toBe("2026-10-23");
    expect(formatMonthDay("2026-01-05T00:00:00Z")).toBe("01-05");
    expect(isSameUtcDay("2026-10-23T00:00:00Z", "2026-10-23T23:59:59Z")).toBe(true);
    expect(isSameUtcDay("2026-10-23T23:59:59Z", "2026-10-24T00:00:00Z")).toBe(false);
  });

  it("drops the day only on the day of now", () => {
    const now = new Date("2026-10-23T12:00:00Z");
    expect(formatWhen("2026-10-23T02:41:17Z", now)).toBe("02:41Z");
    expect(formatWhen("2026-10-24T02:41:17Z", now)).toBe("10-24 02:41Z");
    expect(formatWhen("2026-10-23T02:41:17Z", "2026-10-23")).toBe("02:41Z");
    expect(formatWhen("2026-10-23T02:41:17Z", "2026-10-22")).toBe("10-23 02:41Z");
  });

  it("formats a window with one Z, and with days when it crosses midnight", () => {
    expect(formatHourMinuteRange("2026-11-15T03:10:00Z", "2026-11-15T03:19:59Z")).toBe(
      "03:10–03:19Z",
    );
    expect(formatSpan("2026-11-15T03:10:00Z", "2026-11-15T04:00:00Z")).toBe("03:10–04:00Z");
    expect(formatSpan("2026-11-14T22:00:00Z", "2026-11-15T02:00:00Z")).toBe(
      "11-14 22:00–11-15 02:00Z",
    );
  });

  it("shows a sample time to the millisecond", () => {
    expect(formatClockMillis("2026-11-15T02:08:11.204Z")).toBe("02:08:11.204Z");
    expect(formatClockMillis("2026-11-15T02:08:11Z")).toBe("02:08:11.000Z");
  });

  it("labels days in UTC with fixed English words", () => {
    expect(formatDayMonth("2026-11-05")).toBe("5 Nov");
    expect(formatWeekdayDay("2026-11-17")).toBe("Tue 17");
    expect(formatWeekdayDayMonth("2026-11-17")).toBe("Tue 17 Nov");
    expect(formatWeekdayDayMonth("2026-11-15T23:30:00Z")).toBe("Sun 15 Nov");
    expect(formatWeekdayDayMonth("2026-12-31T00:00:00Z")).toBe("Thu 31 Dec");
  });

  it("counts a short wait as m:ss, rounding up and never negative", () => {
    expect(formatMinuteSecond(18)).toBe("0:18");
    expect(formatMinuteSecond(0.2)).toBe("0:01");
    expect(formatMinuteSecond(65)).toBe("1:05");
    expect(formatMinuteSecond(872)).toBe("14:32");
    expect(formatMinuteSecond(3725)).toBe("62:05");
    expect(formatMinuteSecond(-4)).toBe("0:00");
  });

  it("formats byte sizes in decimal and limits in MiB", () => {
    expect(formatBytes(900)).toBe("900 B");
    expect(formatBytes(412_000)).toBe("412 KB");
    expect(formatBytes(1_800_000)).toBe("1.8 MB");
    expect(formatBytes(4_100_000_000)).toBe("4.1 GB");
    expect(formatMiB(52_428_800)).toBe("50 MiB");
    expect(formatMiB(1_572_864)).toBe("1.5 MiB");
  });
});

/** The edge inputs of the audit's formatter probe, as asserts (QA-2501 to 2503). */
describe("format edges", () => {
  afterEach(() => vi.unstubAllEnvs());
  const production = () => vi.stubEnv("DEV", false);

  it("prints a value that is not a time as Not known in production, never 1970 or NaN", () => {
    production();
    const bad = [
      "",
      "2026",
      "1",
      "2026-10-23 02:41:17",
      "2026-10-23T02:41:17",
      true,
      null,
      [],
      NaN,
    ];
    for (const value of bad) {
      // The runtime inputs a typed caller can't pass; the formatter must not trust them.
      const when = value as never;
      expect(formatAbsolute(when)).toBe(NOT_KNOWN);
      expect(formatShort(when)).toBe(NOT_KNOWN);
      expect(formatClockMillis(when)).toBe(NOT_KNOWN);
      expect(formatCountdown(when, at)).toBe(NOT_KNOWN);
    }
    expect(formatCountdown(null as never, at)).not.toContain("20749");
    expect(formatWhen("x", at)).toBe(NOT_KNOWN);
    expect(isSameUtcDay("x", "x")).toBe(false);
  });

  it("throws on a value that is not a time in dev, so the caller is fixed", () => {
    expect(() => formatAbsolute("" as never)).toThrow(/not known/);
    expect(() => formatCountdown(null as never, at)).toThrow(/not known/);
  });

  it("reads a zone-less time as not known and an offset as an instant", () => {
    production();
    expect(formatAbsolute("2026-10-23 02:41:17")).toBe(NOT_KNOWN);
    expect(formatAbsolute("2026-10-23T02:41:17+02:00")).toBe("2026-10-23 00:41:17Z");
    expect(formatAbsolute("2026-10-23")).toBe("2026-10-23 00:00:00Z");
  });

  it("moves a size that rounds up to the next unit", () => {
    expect(formatBytes(999_999)).toBe("1.0 MB");
    expect(formatBytes(999_500)).toBe("1.0 MB");
    expect(formatBytes(999_499)).toBe("999 KB");
    expect(formatBytes(999_999_999)).toBe("1.0 GB");
    expect(formatBytes(999.6)).toBe("1 KB");
  });

  it("never prints −0, and a unit of one stays singular after rounding", () => {
    expect(formatCount(-0.0004)).toBe("0");
    expect(formatCount(-0)).toBe("0");
    expect(formatCount(-3)).toBe("−3");
    expect(plural(1.0000001, "pass")).toBe("1 pass");
    expect(plural(2, "pass", "passes")).toBe("2 passes");
  });

  it("prints Not known for a number that is not finite", () => {
    production();
    expect(formatDuration(Infinity)).toBe(NOT_KNOWN);
    expect(formatMinuteSecond(NaN)).toBe(NOT_KNOWN);
    expect(formatCount(NaN)).toBe(NOT_KNOWN);
    expect(formatBytes(-1)).toBe(NOT_KNOWN);
    expect(formatMiB(Infinity)).toBe(NOT_KNOWN);
  });

  it("keeps the edges that were right", () => {
    expect(formatDuration(59.6)).toBe("1m 00s");
    expect(formatDuration(-5)).toBe("0s");
    expect(formatCountdown("2026-10-23T02:41:17Z", "2026-10-23T02:41:17Z")).toBe("T+00:00:00");
    expect(initials(" ")).toBe("?");
  });
});
