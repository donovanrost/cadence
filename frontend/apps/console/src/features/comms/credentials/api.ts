import {
  decoders as d,
  request,
  requestWithMeta,
  type ApiResult,
  type Decoded,
  type MissionId,
} from "@/api/index.ts";

/**
 * #1105: a provider-managed transport's delivery credential (setup.md › Provider delivery
 * credentials, #991). One read per transport page, never per spacecraft; the binding id is the
 * transport id. Only a person's session holding `:manage_mission` may read or act. The provider
 * keeps the private key: Cadence takes a CSR and returns only certificates.
 */

export const generationStates = ["current", "previous", "revoked"] as const;
export type GenerationState = (typeof generationStates)[number];

const generation = d.object({
  generation: d.integer,
  /** SHA-256 of the certificate, lowercase hex. */
  fingerprint: d.token,
  state: d.knownText(generationStates),
  expires_at: d.timestamp,
  overlap_ends_at: d.nullable(d.timestamp),
  revoked_at: d.nullable(d.timestamp),
  within_acceptance_window: d.boolean,
});
export type Generation = Decoded<typeof generation>;

/** Current and previous when present, and the latest revoked, newest generation first. */
const credential = d.object({
  credential_ref: d.token,
  provider_binding_id: d.token,
  retired_at: d.nullable(d.timestamp),
  generations: d.array(generation, 20),
});
export type DeliveryCredential = Decoded<typeof credential>;

const issued = d.object({
  credential,
  // free-text: PEM, shown and downloaded as sent, held in memory only
  certificate_pem: d.string,
  // free-text: PEM, as above
  issuer_certificate_pem: d.string,
});
export type Issued = Decoded<typeof issued>;

export const issueReasons = ["initial_enrollment"] as const;
export const rotateReasons = [
  "scheduled_rotation",
  "suspected_compromise",
  "operator_requested",
] as const;
export const revokeReasons = [
  "suspected_compromise",
  "retired_binding",
  "end_overlap",
  "operator_requested",
] as const;
export type RotateReason = (typeof rotateReasons)[number];
export type RevokeReason = (typeof revokeReasons)[number];

export type CredentialKey = Readonly<{
  missionId: MissionId;
  providerId: string;
  transportId: string;
}>;

const path = (k: CredentialKey, suffix = "") =>
  `/missions/${encodeURIComponent(k.missionId)}/providers/${encodeURIComponent(k.providerId)}/delivery-credentials/${encodeURIComponent(k.transportId)}${suffix}`;

/** #1257: `meta.permissions` names who may issue, rotate, revoke and downgrade. */
const readMeta = d.object({
  permissions: d.array(d.known(["delivery_credentials.manage"] as const), 10),
});

/** The read: the credential (null while none is issued), and whether this viewer may change it. */
export type CredentialRead = Readonly<{
  credential: DeliveryCredential | null;
  canManage: boolean;
}>;

export async function fetchDeliveryCredential(
  key: CredentialKey,
  signal?: AbortSignal,
): Promise<ApiResult<CredentialRead>> {
  const r = await requestWithMeta(
    path(key),
    d.nullable(credential),
    readMeta,
    signal ? { signal } : {},
  );
  return r.ok
    ? {
        ok: true,
        value: {
          credential: r.value.value,
          canManage: r.value.meta.permissions.includes("delivery_credentials.manage"),
        },
      }
    : r;
}

export function issueCredential(key: CredentialKey, csrPem: string): Promise<ApiResult<Issued>> {
  return request(path(key, "/issue"), issued, {
    method: "POST",
    body: { csr_pem: csrPem, reason: "initial_enrollment" },
  });
}

export function rotateCredential(
  key: CredentialKey,
  body: Readonly<{ csrPem: string; expectedGeneration: number; reason: RotateReason }>,
): Promise<ApiResult<Issued>> {
  return request(path(key, "/rotate"), issued, {
    method: "POST",
    body: {
      csr_pem: body.csrPem,
      expected_generation: body.expectedGeneration,
      reason: body.reason,
    },
  });
}

/** One certificate by fingerprint (keep_previous only for the current one), or the binding. */
export type RevokeTarget =
  | Readonly<{ fingerprint: string; keepPrevious: boolean }>
  | Readonly<{ binding: true }>;

export function revokeCredential(
  key: CredentialKey,
  target: RevokeTarget,
  reason: RevokeReason,
): Promise<ApiResult<DeliveryCredential>> {
  const body =
    "binding" in target
      ? { target: "binding", reason }
      : { fingerprint: target.fingerprint, keep_previous: target.keepPrevious, reason };
  return request(path(key, "/revoke"), credential, { method: "POST", body });
}

export const downgradeReasons = ["provider_compatibility", "operator_requested"] as const;
export type DowngradeReason = (typeof downgradeReasons)[number];

/**
 * Turn mutual TLS off for this transport: a new version on a plaintext delivery profile, which
 * must give the provider's source addresses (setup.md). `expectedVersion`: the transport's.
 */
export function downgradeTransport(
  key: CredentialKey,
  body: Readonly<{
    expectedVersion: number;
    deliveryProfile: Readonly<{ id: string; version: number }>;
    reason: DowngradeReason;
  }>,
): Promise<ApiResult<Readonly<{ version: number }>>> {
  return request(
    path(key, "/downgrade"),
    d.object({ version: d.integer, delivery_auth: d.literal("plaintext") }),
    {
      method: "POST",
      body: {
        expected_version: body.expectedVersion,
        delivery_profile_ref: body.deliveryProfile,
        reason: body.reason,
      },
    },
  );
}

/** The controller's 422 `invalid_params` reasons (`details.reason`). */
export const invalidReasons = [
  "invalid_delivery_csr",
  "invalid_delivery_generation",
  "invalid_delivery_binding",
  "invalid_delivery_credential_reason",
  "invalid_delivery_revocation_target",
  "invalid_delivery_downgrade",
  "delivery_auth_downgrade_required",
] as const;
export type InvalidReason = (typeof invalidReasons)[number];
export const invalidDetails = d.object({ reason: d.knownText(invalidReasons) });
