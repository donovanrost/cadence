import { decoders, isError, type ApiError, type Decoded } from "@/api";
import { failureOutcome } from "@/features/changes/index.ts";
import { plural } from "@/ui";
import { detailReader, type AccountGrant } from "./api.ts";
export type AccountDetail = Decoded<typeof detailReader>;

/** After revoking a grant: what happened to bookings that used it. */
export const revokedLine = (flagged: number) =>
  flagged === 0
    ? "Revoked. No open bookings used it."
    : `Revoked. ${plural(flagged, "open booking")} now need an operator's review.`;

/** "Stations SVB, NLT · quota 40" or "Everything the account allows". */
export function restrictionText(g: AccountGrant): string {
  const parts = [
    g.allowed_stations?.length ? `Stations ${decoders.joinCut(g.allowed_stations)}` : null,
    g.allowed_services?.length ? `Services ${decoders.joinCut(g.allowed_services)}` : null,
    g.max_quota !== null ? `quota ${g.max_quota}` : null,
  ].filter(Boolean);
  return parts.length > 0 ? parts.join(" · ") : "Everything the account allows";
}

/** One sentence for a refused write (U20). */
export function accountFailure(error: ApiError): string {
  if (isError(error, "account_changed"))
    return "This account changed since you loaded it. Reload and try again.";
  if (isError(error, "account_archived"))
    return "This account is archived, so it can't be granted.";
  if (isError(error, "grant_changed"))
    return "That grant changed since you loaded it. Reload to see it.";
  if (isError(error, "grant_already_revoked")) return "That grant is already revoked.";
  if (isError(error, "account_grant_not_found"))
    return "That grant isn't on this account any more.";
  if (isError(error, "credential_changed"))
    return "The credential changed since you loaded it. Reload to see it.";
  if (isError(error, "credential_already_revoked")) return "The credential is already revoked.";
  return failureOutcome(error, "changed").sentence;
}
