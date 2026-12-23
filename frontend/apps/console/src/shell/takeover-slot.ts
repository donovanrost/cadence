/**
 * The shell's takeover header slot (U19). The header teleports in after its screen's reads, so the
 * slot holds the header's height from the first paint: 52 px (one row), 54 px on a phone, where the
 * empty steps row adds its border. A `display: contents` slot held nothing and dropped the whole
 * shell when the header arrived (QA-MS303, CLS 0.10 to 0.19 on every takeover screen).
 */
export const TAKEOVER_SLOT_CLASS = "block min-h-[52px] flex-none max-md:min-h-[54px]";
