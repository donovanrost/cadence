import type { Decoded } from "@/api";
import { binding, run } from "./api/index.ts";
export type SourceRun = Decoded<typeof run>;
/** For tests: one run row. */
export const sourceRunReader = run;
export type SourceBinding = Decoded<typeof binding>;
