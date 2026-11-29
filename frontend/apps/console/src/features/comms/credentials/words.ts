import {
  detailsOf,
  describeApiError,
  isError,
  isKnown,
  outcomeUnknown,
  type ApiError,
  type Unrecognized,
} from "@/api/index.ts";
import { formatShort, type OpState } from "@/ui";
import {
  invalidDetails,
  type DowngradeReason,
  type Generation,
  type GenerationState,
  type InvalidReason,
  type RevokeReason,
  type RotateReason,
} from "./api.ts";

/** #1105 (plan on the issue, console-approved; ground's answers): delivery credential words. */

/** A current certificate this close to expiry reads as needing a rotation. */
export const RENEW_SOON_MS = 7 * 86_400_000;

const sentenceCase = (key: string) =>
  key.replaceAll("_", " ").replace(/^\w/, (c) => c.toUpperCase());

/** A generation's state as mark + word: what the listener does with it now. */
export function generationView(g: Generation, now: number): { state: OpState; word: string } {
  const state: GenerationState | Unrecognized = g.state;
  if (!isKnown(state)) return { state: "neutral", word: sentenceCase(state.unrecognized) };
  const byState: Readonly<Record<GenerationState, () => { state: OpState; word: string }>> = {
    current: () => {
      if (!g.within_acceptance_window) return { state: "crit", word: "Expired" };
      return Date.parse(g.expires_at) - now < RENEW_SOON_MS
        ? { state: "caution", word: "In use · rotate soon" }
        : { state: "nominal", word: "In use" };
    },
    previous: () =>
      g.within_acceptance_window
        ? {
            state: "caution",
            word: g.overlap_ends_at
              ? `Still accepted until ${formatShort(new Date(g.overlap_ends_at))}`
              : "Still accepted",
          }
        : { state: "off", word: "No longer accepted" },
    revoked: () => ({
      state: "off",
      word: g.revoked_at ? `Revoked ${formatShort(new Date(g.revoked_at))}` : "Revoked",
    }),
  };
  return byState[state]();
}

export const ROTATE_REASON_WORDS: Readonly<Record<RotateReason, string>> = {
  scheduled_rotation: "Scheduled rotation",
  suspected_compromise: "Suspected compromise",
  operator_requested: "Operator requested",
};

export const REVOKE_REASON_WORDS: Readonly<Record<RevokeReason, string>> = {
  suspected_compromise: "Suspected compromise",
  retired_binding: "Transport retired",
  end_overlap: "End the overlap now",
  operator_requested: "Operator requested",
};

export const DOWNGRADE_REASON_WORDS: Readonly<Record<DowngradeReason, string>> = {
  provider_compatibility: "The provider can't use mutual TLS",
  operator_requested: "Operator requested",
};

/** What each rotation does, said before it's sent (setup.md: a compromise revokes both). */
export function rotateConsequence(reason: RotateReason): string {
  return reason === "suspected_compromise"
    ? "This revokes both certificates now accepted as it installs the new one. The provider's deliveries are refused until the new certificate is installed there."
    : "The current certificate stays accepted for up to 24 hours, or until it expires, while the provider switches to the new one.";
}

/** The 422 reasons (`details.reason`), worded; a reason this console doesn't know reads generic. */
const INVALID_WORDS: Readonly<Record<InvalidReason, string>> = {
  invalid_delivery_csr:
    "That isn't a signing request Cadence can sign. It needs a P-256, P-384, P-521 or RSA key of at least 3072 bits, signed with SHA-256 or stronger. Nothing was issued.",
  invalid_delivery_generation:
    "That isn't this transport's current certificate any more, so nothing was done. The credential has been read again.",
  invalid_delivery_binding:
    "This transport can't take a delivery credential: it must be an active provider-managed transport of this provider. Nothing changed.",
  invalid_delivery_credential_reason: "That reason doesn't apply to this action. Nothing changed.",
  invalid_delivery_revocation_target:
    "Cadence couldn't tell which certificate to revoke, or the previous one can't be kept for that reason. Nothing changed.",
  // #1257 setup.md: the request's shape (a plaintext profile of this provider, a reason).
  invalid_delivery_downgrade:
    "Choose a plaintext delivery profile of this provider and a reason. Nothing changed.",
  // ground (#1105 answer 3): the address check on an mTLS → plaintext move.
  delivery_auth_downgrade_required:
    "That delivery profile can't replace mutual TLS: it doesn't give valid addresses the provider connects from. Nothing changed.",
};

export type CredentialAction = "issue" | "rotate" | "revoke" | "downgrade";

const UNCLEAR: Readonly<Record<CredentialAction, string>> = {
  issue:
    "It isn't clear whether a certificate was issued. The credential has been read again: check it before trying again.",
  rotate:
    "It isn't clear whether the certificate was rotated. The credential has been read again: check it before trying again.",
  revoke:
    "It isn't clear whether anything was revoked. The credential has been read again: check it before trying again.",
  downgrade:
    "It isn't clear whether the transport moved to plaintext. It has been read again: check it before trying again.",
};

/** A refused or unclear write, in words; `reread`: the panel reads the credential again. */
export function credentialFailure(
  error: ApiError,
  action: CredentialAction,
): { sentence: string; reread: boolean } {
  if (error.kind === "malformed")
    return action === "revoke" || action === "downgrade"
      ? { sentence: UNCLEAR[action], reread: true }
      : {
          sentence:
            "Cadence answered, but the certificates couldn't be shown. If a new certificate is listed, rotate with a fresh signing request to get its certificates.",
          reread: true,
        };
  if (error.kind === "unavailable") {
    if (error.serverCode === "delivery_issuer_unavailable")
      return {
        sentence:
          "Cadence can't issue certificates on this deployment yet: its issuing certificate isn't set up. Nothing was issued.",
        reread: false,
      };
    if (error.status === 0 || outcomeUnknown(error))
      return { sentence: UNCLEAR[action], reread: true };
  }
  if (error.kind === "forbidden")
    return {
      sentence:
        "Only an organization admin can change this transport's delivery credentials. Nothing changed.",
      reread: false,
    };
  if (isError(error, "delivery_credential_not_found"))
    return {
      sentence:
        "This transport or its credential isn't available any more, so nothing changed. It has been read again.",
      reread: true,
    };
  if (isError(error, "version_conflict"))
    return {
      sentence: `The ${action === "downgrade" ? "transport" : "credential"} changed since you opened it, so nothing was done. It has been read again.`,
      reread: true,
    };
  const reason = detailsOf(error, invalidDetails)?.reason;
  if (reason && isKnown(reason))
    return { sentence: INVALID_WORDS[reason], reread: reason === "invalid_delivery_generation" };
  if (isError(error, "invalid_params"))
    return { sentence: "Cadence couldn't accept that request. Nothing changed.", reread: false };
  return { sentence: describeApiError(error), reread: false };
}
