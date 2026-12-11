import type { Decoded } from "@/api";
import { blastRadiusReader } from "./api/index.ts";
export type BlastRadius = Decoded<typeof blastRadiusReader>;
