import type { Decoded } from "@/api";
import { blastRadiusReader } from "./api/index.ts";
export type BlastRadius = Decoded<typeof blastRadiusReader>;

/** The part of a mission's or a source's binding this table reads. */
export type BindingRow = {
  id: string;
  logical_source: string;
  status: "active" | "disabled" | "superseded" | "unrecognized";
  shared?: boolean | undefined;
};
