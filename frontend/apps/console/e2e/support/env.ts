import { fileURLToPath } from "node:url";

// dev/stack env loads the worktree's URL and credentials through mise.
export const BASE_URL =
  process.env["BASE_URL"] ?? `http://127.0.0.1:${process.env["PORT"] ?? "4001"}`;

export interface Persona {
  readonly key: PersonaKey;
  readonly email: string;
  readonly password: string;
}

export type PersonaKey = "admin" | "operator" | "second" | "orgAdmin" | "orgAdmin2";

function required(key: string): string {
  const value = process.env[key];
  if (!value) throw new Error(`${key} is required; run dev/stack up and use mise exec`);
  return value;
}

const personaPassword = required("E2E_PERSONA_PASSWORD");

/**
 * admin: the environment administrator, a platform admin with no membership. Its saved session is
 *   outside admin mode (sign-in never turns it on, #1290); specs that need platform authority take
 *   the step-up with `enterAdminModeByApi` (support/sign-in.ts). Admin mode masks capability gating.
 * operator / second: organization members (two-person rule needs two distinct users).
 * orgAdmin: organization_admin without platform administration.
 */
export const PERSONAS: Readonly<Record<PersonaKey, Persona>> = {
  admin: {
    key: "admin",
    email: process.env["CADENCE_ADMIN_EMAIL"] ?? "admin@example.com",
    password: required("CADENCE_ADMIN_PASSWORD"),
  },
  operator: { key: "operator", email: "qa-operator@example.com", password: personaPassword },
  second: { key: "second", email: "qa-second@example.com", password: personaPassword },
  orgAdmin: { key: "orgAdmin", email: "qa-org-admin@example.com", password: personaPassword },
  /** A second organization admin, for approvals the author can't give (#38, policy versions). */
  orgAdmin2: { key: "orgAdmin2", email: "qa-org-admin-2@example.com", password: personaPassword },
};

/** Saved browser session for a persona, written by auth.setup.ts. */
export function storageStateFor(key: PersonaKey): string {
  return fileURLToPath(new URL(`../.auth/${key}.json`, import.meta.url));
}

export const ADMIN_STORAGE_STATE = storageStateFor("admin");

/**
 * Specs run as an organization admin by default. The env administrator has no Reflect Orbital
 * membership: it opens the org only in admin mode (qa #15).
 */
export const DEFAULT_STORAGE_STATE = storageStateFor("orgAdmin");

// Seeded demo data (dev/seed/earendil.exs). dev/stack writes the generated ids to mise.local.toml.
export const DEMO = {
  organizationName: process.env["E2E_ORG_NAME"] ?? "Reflect Orbital",
  organizationId: required("E2E_ORG_ID"),
  organizationSlug: process.env["E2E_ORG_SLUG"] ?? "reflect-orbital",
  missionName: process.env["E2E_MISSION_NAME"] ?? "Earendil",
  missionId: required("E2E_MISSION_ID"),
  missionSlug: process.env["E2E_MISSION_SLUG"] ?? "earendil",
  spacecraftCount: Number(process.env["E2E_SPACECRAFT_COUNT"] ?? "500"),
} as const;
