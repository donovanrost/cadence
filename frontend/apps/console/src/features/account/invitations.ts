import {
  decoders as d,
  detailsOf,
  invitationState,
  isError,
  isKnown,
  roleText,
  type ApiError,
  type InvitationState,
} from "@/api";
import { formatShort } from "@/ui";
import type { MyInvitation } from "./api.ts";

/** `Acme Space · Member · invited by Mira K. on 11-10` (People.md Account). */
export function invitationLine(i: MyInvitation): string {
  const roleWord = roleText(i.role);
  const by = i.invited_by?.name ? `invited by ${i.invited_by.name}` : "invited";
  return `${i.organization.name} · ${roleWord} · ${by} on ${formatShort(new Date(i.invited_at)).slice(0, 5)}`;
}

const notPendingWords: Readonly<Record<InvitationState, string>> = {
  pending: "",
  accepted: "You've already accepted it.",
  revoked: "It was withdrawn by the organization.",
  withdrawn: "It was withdrawn by the organization.",
  declined: "You've already declined it.",
  expired: "It expired.",
};

/** 404 (unknown or not yours, same answer) and 409 invitation_not_pending (by details.status). */
export function invitationFailure(e: ApiError): string | null {
  if (e.kind === "not_found") return "This invitation isn't available any more.";
  if (isError(e, "invitation_not_pending")) {
    const status = detailsOf(e, d.object({ status: invitationState }))?.status;
    const why = status && isKnown(status) ? notPendingWords[status] : "";
    return `This invitation isn't pending any more. ${why}`.trim();
  }
  return null;
}
