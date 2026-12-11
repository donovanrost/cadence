import type { History } from "./api.ts";

export type Attempt = History["attempts"][number];
export type HistoryVerifier = History["verifiers"][number];
