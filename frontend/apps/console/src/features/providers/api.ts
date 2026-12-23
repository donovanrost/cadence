import type { OrganizationId, Reader } from "@/api/index.ts";
import {
  actor,
  decoders,
  recordOf,
  request,
  type ApiResult,
  type Decoded,
  orNull,
  decoders as d,
} from "@/api";
import { schemaFieldReader, type KindSchema } from "@/features/changes/index.ts";
import type { OpState } from "@/ui";
import { ingestionModes } from "./ingestion.ts";

/** Contract: docs/apogee/api/setup.md, `GET /organizations/:id/provider-accounts` (PA1). */
const { array, cut, integer, nullable, object, string, timestamp, token } = decoders;

const account = object({
  id: token,
  name: string,
  provider: object({ key: token, label: string }),
  // known: one new status mustn't fail the whole list (api-ops L13 adds credential_revoked).
  status: decoders.known([
    "connected",
    "expiring",
    "auth_failed",
    "credential_revoked",
    "not_checked",
  ] as const),
  status_detail: nullable(string),
  expires_at: nullable(timestamp),
  last_success_at: nullable(timestamp),
  // The missions an account is granted to grow with the organization: read the first 500.
  missions: cut(object({ id: token, name: string }), 500, "Account missions"),
  added_at: timestamp,
  added_by: nullable(actor),
  /** The current version's event ingestion mode (api-ops, 11-16); absent on older reads. */
  event_ingestion_mode: decoders.optional(nullable(decoders.knownText(ingestionModes))),
});
export const accountsReader = object({
  // An organization's accounts have no server limit: read the first 500 and count the rest.
  accounts: cut(account, 500, "Provider accounts"),
  // bound: the fixed provider types (apps/cadence_ground_network/lib/cadence/ground_network/provider_account_directory.ex:36)
  adapters: array(object({ key: token, label: string }), 100),
  // bound: the viewer's fixed permission words (apps/cadence_ground_network/lib/cadence/ground_network/provider_account_directory.ex:81)
  permissions: array(token, 50),
});
export type ProviderAccount = Decoded<typeof account>;
export type ProviderAccounts = Decoded<typeof accountsReader>;

export function fetchProviderAccounts(
  organizationId: OrganizationId,
  signal: AbortSignal,
): Promise<ApiResult<ProviderAccounts>> {
  return request(
    `/organizations/${encodeURIComponent(organizationId)}/provider-accounts`,
    accountsReader,
    { signal },
  );
}

/** What a credential test verified or failed on (setup.md): the reference, later the provider. */
const testParts = ["reference", "provider"] as const;
const testReader = object({
  ok: decoders.boolean,
  checked: array(decoders.knownText(testParts), 10),
  failed: decoders.optional(nullable(decoders.knownText(testParts))),
  reason: decoders.optional(nullable(string)),
  message: string,
});
export type TestResult = Decoded<typeof testReader>;
const base = (orgId: OrganizationId) => `/organizations/${encodeURIComponent(orgId)}`;
const accountPath = (orgId: OrganizationId, id: string) =>
  `${base(orgId)}/provider-accounts/${encodeURIComponent(id)}`;

/** Checks the credential reference resolves; `checked` says what was verified (not the provider yet). */
export function testAccount(
  orgId: OrganizationId,
  accountId: string,
): Promise<ApiResult<TestResult>> {
  return request(`${accountPath(orgId, accountId)}/test`, testReader, { method: "POST", body: {} });
}

/** ux: never "Connected" unless the provider itself was checked. */
export function testSentence(r: TestResult): { tone: "nominal" | "info" | "crit"; text: string } {
  if (!r.ok)
    return {
      tone: "crit",
      text:
        r.failed === "reference"
          ? `Reference not found in its secret store. ${r.message}`
          : r.failed === "provider"
            ? `The provider rejected the credential. ${r.message}`
            : r.message,
    };
  return r.checked.includes("provider")
    ? { tone: "nominal", text: `Connected. ${r.message}` }
    : {
        tone: "info",
        text: "Reference found · the provider wasn't contacted (provider sign-in checks aren't available yet).",
      };
}

/** `{key, fields}` (kind-schema fields), read as a KindSchema named after the adapter. */
export async function fetchAdapterSchema(
  key: Readonly<{ orgId: OrganizationId; adapter: string }>,
  signal: AbortSignal,
): Promise<ApiResult<KindSchema>> {
  const result = await request(
    `${base(key.orgId)}/provider-adapters/${encodeURIComponent(key.adapter)}/schema`,
    // bound: an adapter's fixed settings field list (apps/cadence_ground_network/lib/cadence/ground_network/provider_clients.ex:105)
    object({ key: token, fields: array(schemaFieldReader, 100) }),
    { signal },
  );
  return result.ok
    ? { ok: true, value: { kind: result.value.key, fields: result.value.fields } }
    : result;
}

export type Credential = Readonly<{ backend: string; key: string }>;
const written = object({ id: token, version: nullable(integer) });

export function createAccount(
  orgId: OrganizationId,
  body: Readonly<{
    provider_key: string;
    name: string;
    settings: Readonly<Record<string, unknown>>;
    credential: Credential;
  }>,
): Promise<ApiResult<Decoded<typeof written>>> {
  return request(`${base(orgId)}/provider-accounts`, written, { method: "POST", body });
}

/** A new version for settings/credential; a rename alone writes no version (version null). */
export function updateAccount(
  orgId: OrganizationId,
  id: string,
  body: Readonly<{
    name?: string;
    settings?: Readonly<Record<string, unknown>>;
    credential?: Credential;
  }>,
): Promise<ApiResult<Decoded<typeof written>>> {
  return request(accountPath(orgId, id), written, { method: "PUT", body });
}

export function removeAccount(orgId: OrganizationId, id: string): Promise<ApiResult<unknown>> {
  return request(accountPath(orgId, id), (v) => v, { method: "DELETE", body: {} });
}

/** 422 `details` keyed by field path ("credential.key", "settings.base_url", "name"). */
export function fieldErrors(details: unknown): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(recordOf(details) ?? {})) {
    const text = Array.isArray(v) ? v.filter((x) => typeof x === "string").join(" ") : v;
    if (typeof text === "string" && text) out[k.replace(/^settings\./, "")] = text;
  }
  return out;
}

/** Status is real only: not checked is its own (stale-hatched) state, never "connected". */
export function statusTag(a: ProviderAccount): { state: OpState; label: string } {
  switch (a.status) {
    case "connected":
      // The server's check only resolves the reference today (ux): never claim the provider. With a
      // last successful call, that column carries the contact (ux §7 #10).
      return {
        state: "off",
        label: a.last_success_at ? "Reference OK" : "Reference OK · provider not contacted",
      };
    case "expiring":
      return { state: "caution", label: "Credentials expiring" };
    case "auth_failed":
      return { state: "crit", label: "Auth failed" };
    case "credential_revoked":
      return { state: "crit", label: "Credential revoked" };
    case "not_checked":
      return { state: "stale", label: "Not checked" };
    case "unrecognized":
      return { state: "neutral", label: "Status not known" };
  }
}

/**
 * L13 provider-account grants and credential revoke (plans/providers.md, proposed to api-ops
 * 11-13). Org admins only (:manage_provider_accounts). Expected versions stand in for the
 * evidence map; the server rebuilds it.
 */
const path = (orgId: OrganizationId, accountId: string) =>
  `/organizations/${encodeURIComponent(orgId)}/provider-accounts/${encodeURIComponent(accountId)}`;

const raw: Reader<unknown> = (value) => value;

const grant = d.object({
  id: d.token,
  version: d.integer,
  mission: d.object({ id: d.token, name: d.string }),
  state: d.known(["active", "revoked"] as const),
  allowed_services: d.nullable(d.cut(d.string, 500, "Allowed services or stations")),
  allowed_stations: d.nullable(d.cut(d.string, 500, "Allowed services or stations")),
  max_quota: d.nullable(d.integer),
  // free-text: the reason the admin gave when granting it.
  reason: d.nullable(d.string),
  granted_by: orNull(actor),
  granted_at: d.timestamp,
  revoked_by: orNull(actor),
  revoked_at: d.nullable(d.timestamp),
  // free-text: the reason given when revoking it.
  revoke_reason: d.nullable(d.string),
});

export type AccountGrant = Decoded<typeof grant>;

/** PA2: the account's version, credential, guardrails and grants. */
export const detailReader = d.object({
  account: d.object({
    id: d.token,
    version: d.integer,
    credential: d.object({
      // free-text: a masked secret reference, shown as is; never the secret.
      ref: d.string,
      /** null only when status is 'missing' (api-ops drift sweep). */
      version: d.nullable(d.integer),
      // 'missing': no credential is registered under the reference (accounts made unvalidated).
      status: d.known(["active", "revoked", "missing"] as const),
    }),
    /** null = no restriction on the account (api-ops 74ad20816). */
    guardrails: d.object({
      allowed_services: d.nullable(d.cut(d.string, 500, "Allowed services or stations")),
      allowed_stations: d.nullable(d.cut(d.string, 500, "Allowed services or stations")),
    }),
  }),
  // A grant per mission the account serves: read the first 500 and count the rest.
  grants: d.cut(grant, 500, "Account grants"),
  // bound: one page of 50 (apps/cadence_ground_network/lib/cadence/ground_network/provider_account_detail.ex `@grantable_page`); `grantable_total` counts all
  grantable_missions: d.array(d.object({ id: d.token, name: d.string }), 50),
  grantable_total: d.integer,
  permissions: d.array(d.known(["provider_accounts.manage"] as const), 10),
});

export type AccountKey = Readonly<{ orgId: OrganizationId; accountId: string }>;

export function fetchAccountDetail(k: AccountKey, signal: AbortSignal) {
  return request(path(k.orgId, k.accountId), detailReader, { signal });
}

export type GrantBody = Readonly<{
  mission_id: string;
  allowed_stations?: readonly string[];
  max_quota?: number;
  reason?: string;
  expected_account_version: number;
}>;

export function grantToMission(k: AccountKey, body: GrantBody) {
  return request(`${path(k.orgId, k.accountId)}/grants`, d.object({ grant }), {
    method: "POST",
    body,
  });
}

export function revokeGrant(k: AccountKey, g: AccountGrant, reason: string) {
  return request(
    `${path(k.orgId, k.accountId)}/grants/${encodeURIComponent(g.id)}/revoke`,
    d.object({ grant, flagged_reservations: d.integer }),
    { method: "POST", body: { reason, expected_grant_version: g.version } },
  );
}

export function revokeCredential(k: AccountKey, credentialVersion: number, reason: string) {
  return request(`${path(k.orgId, k.accountId)}/credential/revoke`, d.object({ account: raw }), {
    method: "POST",
    body: { reason, expected_credential_version: credentialVersion },
  });
}

/** PA1 history (api c06a70c0): versions newest first, each with its changes against the one before. */
export const versionsReader = d.object({
  id: d.token,
  name: d.string,
  current_version: d.nullable(d.integer),
  // An account's saved versions grow with its history: read the first 1,000 and count the rest.
  versions: d.cut(
    d.object({
      version: d.integer,
      created_at: d.timestamp,
      actor: orNull(actor),
      // bound: one entry per changed account field of a fixed list (apps/cadence_ground_network/lib/cadence/ground_network/provider_account_history.ex:68)
      changes: d.array(
        d.object({
          field: d.string,
          label: d.nullable(d.string),
          before: (v: unknown) => (v === undefined ? null : v),
          after: (v: unknown) => (v === undefined ? null : v),
        }),
        200,
      ),
    }),
    1000,
    "Account versions",
  ),
});

export type AccountVersions = Decoded<typeof versionsReader>;

export function fetchAccountVersions(
  key: Readonly<{ orgId: OrganizationId; id: string }>,
  signal: AbortSignal,
): Promise<ApiResult<AccountVersions>> {
  return request(
    `/organizations/${encodeURIComponent(key.orgId)}/provider-accounts/${encodeURIComponent(key.id)}/versions`,
    versionsReader,
    { signal },
  );
}
