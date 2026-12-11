import { isKnown, type Role } from "@/api";
import type { SessionOrganization } from "@/api/session.ts";
import type { RouteLocationRaw } from "vue-router";
import type { Notice } from "./api.ts";

/** Where the organization opens: its home, when the session has it with a mission to open. */
export function organizationLink(
  notice: Notice,
  organizations: readonly SessionOrganization[],
): { name: string; to: RouteLocationRaw | null } {
  const org = organizations.find((o) => o.id === notice.organization.id);
  const name = org?.name ?? notice.organization.name?.trim() ?? "";
  return {
    name: name === "" ? "an organization" : name,
    to: org && org.missions.length > 0 ? { name: "org.home", params: { org: org.slug } } : null,
  };
}

/** The role inside the sentence, keyed by the role vocabulary ("as a member"). */
const roleInSentence: Readonly<Record<Role, string>> = {
  organization_admin: "an org admin",
  member: "a member",
};

type NoticeKind = Notice["kind"];
/** The words around the organization's name, by kind (U20: a kind it doesn't know says so). */
const kindWords: Readonly<Record<NoticeKind, (n: Notice) => { before: string; after: string }>> = {
  organization_access_granted: (n) => ({
    before: "You were added to ",
    after: ` as ${isKnown(n.role) ? roleInSentence[n.role] : n.role.unrecognized}.`,
  }),
  unrecognized: () => ({ before: "A notice this console doesn't recognize, about ", after: "." }),
};

export const noticeWords = (notice: Notice) => kindWords[notice.kind](notice);
