import type { OrganizationId, MissionId } from "@/api/index.ts";
import {
  decoders,
  invitationState,
  invitedBy,
  request,
  role,
  roleText,
  roles,
  type ApiResult,
  type Decoded,
  type Role,
  decoders as d,
} from "@/api";

/** Requested shapes: docs/apogee/plans/setup-shapes.md §O (final contract in api/setup.md). */
const { array, cut, nullable, object, oneOf, string, timestamp, token } = decoders;

/** Roles are the shared entity vocabulary (typing §12 A5); re-exported for People's own callers. */
export { roles, type Role } from "@/api";

const member = object({
  user_id: token,
  display_name: nullable(string),
  email: string,
  role,
  // bound: the fixed capability catalogue a scope can hold (apps/cadence_web/lib/cadence_web/console/capabilities.ex:25)
  capabilities: array(token, 100),
  joined_at: nullable(timestamp),
});
const invitation = object({
  id: token,
  email: string,
  role,
  invited_by: invitedBy,
  sent_at: timestamp,
  expires_at: nullable(timestamp),
  /** api-ops L5/L21: `declined` when the invitee turns it down. */
  /** Shared vocabulary (typing §12 A5); People lists pending, expired and declined ones. */
  status: invitationState,
});

export const peopleReader = object({
  // A list that grows with the organization's members: read the first 10,000 and count the rest.
  members: cut(member, 10_000, "People"),
  invitations: cut(invitation, 10_000, "Invitations"),
  // bound: the fixed organization capability catalogue (apps/cadence_platform/lib/cadence/platform/organization_people.ex:22)
  permissions: array(token, 50),
});
export type People = Decoded<typeof peopleReader>;
export type Member = Decoded<typeof member>;
export type Invitation = Decoded<typeof invitation>;

const base = (organizationId: OrganizationId) =>
  `/organizations/${encodeURIComponent(organizationId)}`;

export function fetchPeople(
  organizationId: OrganizationId,
  signal: AbortSignal,
): Promise<ApiResult<People>> {
  return request(`${base(organizationId)}/people`, peopleReader, { signal });
}

/** POST result: the invitation plus whether an email went out (`unavailable`: no mail delivery). */
const invited = (value: unknown, path = "") => ({
  invitation: invitation(value, path),
  delivery: object({ delivery: oneOf(["submitted", "unavailable"]) })(value, path).delivery,
});
export type Invited = ReturnType<typeof invited>;

export function sendInvitation(
  organizationId: OrganizationId,
  body: Readonly<{ email: string; role: Role }>,
): Promise<ApiResult<Invited>> {
  return request(`${base(organizationId)}/invitations`, invited, { method: "POST", body });
}

export function inviteFailure(code: string | null, message: string): string {
  switch (code) {
    case "already_member":
      return "They're already a member of this organization.";
    case "already_invited":
      return "They already have a pending invitation.";
    case "forbidden":
      return "Only an organization admin can invite people.";
    case null:
    default:
      return message;
  }
}

/** `Org admin` / `Member`, or the server's word for a role the console doesn't know. */
export const roleLabel = roleText;

/** Command / Second GO come from server-evaluated capabilities, never the role name (DECISIONS #2). */
export const canCommand = (m: Member) => m.capabilities.includes("command.request");
export const canApprove = (m: Member) => m.capabilities.includes("command.approve");

export function matchesPerson(m: Member, query: string): boolean {
  const q = query.trim().toLowerCase();
  if (q === "") return true;
  return [m.display_name ?? "", m.email, roleLabel(m.role)].some((t) =>
    t.toLowerCase().includes(q),
  );
}

const serviceIdentity = object({
  id: token,
  name: string,
  scope_summary: string,
  // bound: the fixed capability catalogue a service identity is issued from (capabilities.ex:25)
  capabilities: array(token, 100),
  mission: nullable(object({ id: token, name: string })),
  last_used_at: nullable(timestamp),
  key_created_at: nullable(timestamp),
});
export const serviceIdentitiesReader = object({
  service_identities: cut(serviceIdentity, 1000, "Service identities"),
  rotation_policy_days: nullable(decoders.integer),
});
export type ServiceIdentities = Decoded<typeof serviceIdentitiesReader>;

export function fetchServiceIdentities(
  organizationId: OrganizationId,
  signal: AbortSignal,
): Promise<ApiResult<ServiceIdentities>> {
  return request(`${base(organizationId)}/service-identities`, serviceIdentitiesReader, { signal });
}

/** Key age warning only against a real org policy; never an invented number (People.md U3). */
export function keyAgeWarning(
  keyCreatedAt: string | null,
  policyDays: number | null,
  now: Date,
): string | null {
  if (keyCreatedAt === null || policyDays === null) return null;
  const days = Math.floor((now.getTime() - Date.parse(keyCreatedAt)) / 86_400_000);
  return days > policyDays ? `Key is ${days} days old; rotation policy is ${policyDays}.` : null;
}

/**
 * An invitation's status as a tag (qa: accepted and withdrawn read "Pending"). Exhaustive: a new
 * status won't compile until it has words. `revoked` is an admin's withdraw (U32 "Withdrawn").
 */
export function invitationTag(status: Invitation["status"]): {
  state: "neutral" | "nominal" | "caution" | "off";
  label: string;
} {
  if (typeof status !== "string") return { state: "off", label: status.unrecognized };
  switch (status) {
    case "pending":
      return { state: "neutral", label: "Pending" };
    case "accepted":
      return { state: "nominal", label: "Accepted" };
    case "expired":
      return { state: "caution", label: "Expired" };
    case "declined":
      return { state: "off", label: "Declined" };
    case "revoked":
    case "withdrawn":
      return { state: "off", label: "Withdrawn" };
    default: {
      const never: never = status;
      return never;
    }
  }
}

/** O5 people administration (api 1b4defb8, setup.md). All need org.manage_members. */
const membersBase = (orgId: OrganizationId) => `/organizations/${encodeURIComponent(orgId)}`;

const membershipReader = d.object({
  user_id: d.token,
  role: d.oneOf(roles),
  state: d.oneOf(["active", "revoked"]),
});

export function setRole(orgId: OrganizationId, userId: string, role: Role) {
  return request(`${membersBase(orgId)}/people/${encodeURIComponent(userId)}`, membershipReader, {
    method: "PUT",
    body: { role },
  });
}

export function removeMember(orgId: OrganizationId, userId: string) {
  return request(`${membersBase(orgId)}/people/${encodeURIComponent(userId)}`, membershipReader, {
    method: "DELETE",
  });
}

/** 201 a fresh invitation (new id; the old link stops working). Only the new id matters here. */
export function resendInvitation(orgId: OrganizationId, invitationId: string) {
  return request(
    `${membersBase(orgId)}/invitations/${encodeURIComponent(invitationId)}/resend`,
    d.object({ id: d.token }),
    { method: "POST", body: {} },
  );
}

export function revokeInvitation(
  orgId: OrganizationId,
  invitationId: string,
): Promise<ApiResult<null>> {
  return request(
    `${membersBase(orgId)}/invitations/${encodeURIComponent(invitationId)}`,
    () => null,
    {
      method: "DELETE",
    },
  );
}

/** O4 command policies (api commanding.md): keys + parameters; the console writes the sentences. */
export const policyKeys = [
  "command_classification",
  "policy_hint",
  "fleet_reach",
  "no_self_approval",
] as const;

export const policiesReader = d.object({
  // bound: four fixed policies (apps/cadence_commanding/lib/cadence/commanding/requests/contracts/command_policy.ex:63)
  policies: d.array(
    d.object({
      key: d.knownText(policyKeys),
      parameters: (v: unknown) => (v && typeof v === "object" ? v : {}),
    }),
    50,
  ),
});

export function fetchCommandPolicies(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<Decoded<typeof policiesReader>>> {
  return request(`/missions/${encodeURIComponent(missionId)}/command-policies`, policiesReader, {
    signal,
  });
}

/** O6 service identity writes (api, setup.md). Org admins only; the token appears ONCE. */
const servicesBase = (orgId: OrganizationId) =>
  `/organizations/${encodeURIComponent(orgId)}/service-identities`;

export type ServiceScope = "organization_admin" | "mission_admin";

export const issuedReader = d.object({
  service_identity: d.object({
    id: d.token,
    name: d.string,
    capabilities: d.array(d.token, 20),
    mission_id: d.nullable(d.token),
  }),
  api_token: d.string,
});

export type Issued = Decoded<typeof issuedReader>;

export function createServiceIdentity(
  orgId: OrganizationId,
  body: Readonly<{ name: string; scope: ServiceScope; missionId: string | null }>,
): Promise<ApiResult<Issued>> {
  return request(servicesBase(orgId), issuedReader, {
    method: "POST",
    body: {
      name: body.name,
      capabilities: [body.scope],
      ...(body.scope === "mission_admin" ? { mission_id: body.missionId } : {}),
    },
  });
}

/** The old token stops working immediately. */
export function rotateServiceIdentity(
  orgId: OrganizationId,
  id: string,
): Promise<ApiResult<Issued>> {
  return request(`${servicesBase(orgId)}/${encodeURIComponent(id)}/rotate`, issuedReader, {
    method: "POST",
    body: {},
  });
}

/** 204: disabled; the token stops working and it leaves the directory. */
export function revokeServiceIdentity(orgId: OrganizationId, id: string): Promise<ApiResult<null>> {
  return request(`${servicesBase(orgId)}/${encodeURIComponent(id)}`, () => null, {
    method: "DELETE",
  });
}
