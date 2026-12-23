import { fieldErrors, isError, invitedBy, role, requestPage, type Page } from "@/api";
import {
  decoders as d,
  request,
  type ApiError,
  type ApiResult,
  type Decoded,
  outcomeUnknown,
} from "@/api";

/** Account: password and sessions (api session.md "Account"). The signed-in user's own account. */
export const sessionsReader = d.object({
  sessions: d.cut(
    d.object({ id: d.token, started_at: d.timestamp, expires_at: d.timestamp, current: d.boolean }),
    500,
    "Account sessions",
  ),
});
export type AccountSessions = Decoded<typeof sessionsReader>;
export type AccountSession = AccountSessions["sessions"][number];

export function changePassword(
  body: Readonly<{ current_password: string; new_password: string }>,
): Promise<ApiResult<null>> {
  return request("/account/password", () => null, { method: "PUT", body });
}

export function fetchSessions(
  _key: true,
  signal: AbortSignal,
): Promise<ApiResult<AccountSessions>> {
  return request("/account/sessions", sessionsReader, { signal });
}

export function signOutSession(id: string): Promise<ApiResult<null>> {
  return request(`/account/sessions/${encodeURIComponent(id)}`, () => null, { method: "DELETE" });
}

export function signOutOthers(): Promise<ApiResult<{ revoked: number }>> {
  return request("/account/sessions", d.object({ revoked: d.integer }), { method: "DELETE" });
}

export const PASSWORD_MIN = 12;

/** Client checks before sending (the server re-validates). Keyed by field. */
export function passwordProblems(
  current: string,
  next: string,
  confirm: string,
): Record<string, string> {
  const out: Record<string, string> = {};
  if (!current) out["current"] = "Enter your current password.";
  if (next.length < PASSWORD_MIN) out["next"] = `Use at least ${PASSWORD_MIN} characters.`;
  else if (next === current) out["next"] = "Choose a password different from the current one.";
  if (confirm !== next) out["confirm"] = "The two new passwords don't match.";
  return out;
}

/** Password errors: inline where they belong; U20 on a dropped connection. */
export function passwordFailure(
  e: ApiError,
): Readonly<{ text: string | null; fields: Record<string, string> }> {
  if (isError(e, "current_password_incorrect"))
    return { text: null, fields: { current: "That isn't your current password." } };
  if (isError(e, "password_managed_externally"))
    return {
      text: "Your password is managed by this environment's configuration, so it can't be changed here.",
      fields: {},
    };
  const next = fieldErrors(e)["new_password"];
  if (next) return { text: null, fields: { next } };
  if (outcomeUnknown(e))
    return {
      text: "No clear answer from the server, so your password may or may not have changed. Try signing in with the new one in another window before changing it again.",
      fields: {},
    };
  return {
    text: `Your password didn't change. ${"message" in e ? e.message : ""}`.trim(),
    fields: {},
  };
}

/** Contract: api cfdf79f7 (L21): the signed-in user's pending invitations to other organizations. */
const organization = d.object({ id: d.token, slug: d.token, name: d.string });

const invitation = d.object({
  id: d.token,
  organization,
  role,
  invited_by: invitedBy,
  invited_at: d.timestamp,
  expires_at: d.nullable(d.timestamp),
});

export const myInvitationsReader = d.object({
  invitations: d.cut(invitation, 200, "My invitations"),
});

export type MyInvitation = Decoded<typeof invitation>;

export async function fetchMyInvitations(
  _key: true,
  signal: AbortSignal,
): Promise<ApiResult<readonly MyInvitation[]>> {
  const r = await request("/account/invitations", myInvitationsReader, { signal });
  return r.ok ? { ok: true, value: r.value.invitations } : r;
}

export function acceptInvitation(id: string) {
  return request(
    `/account/invitations/${encodeURIComponent(id)}/accept`,
    d.object({ organization, role }),
    { method: "POST", body: {} },
  );
}

export function declineInvitation(id: string) {
  return request(
    `/account/invitations/${encodeURIComponent(id)}/decline`,
    d.object({ id: d.token, status: d.known(["declined"] as const) }),
    { method: "POST", body: {} },
  );
}

/**
 * #709 (session.md "Account: notices"): the signed-in person's notices, the legacy bell's. The
 * server lists only the kinds the console words, and `unread_notices_count` counts the same rows.
 */
export const noticeKinds = ["organization_access_granted"] as const;

export const noticeReader = d.object({
  id: d.token,
  kind: d.known(noticeKinds),
  organization: d.object({
    id: d.token,
    // free-text: the organization's display name when the person was added.
    name: d.nullable(d.string),
  }),
  role,
  created_at: d.timestamp,
  read_at: d.nullable(d.timestamp),
});

export type Notice = Decoded<typeof noticeReader>;

/** The server's page size, and the most a page may carry. */
const PAGE = 50;

export async function fetchNoticesPage(
  _key: true,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<Notice, undefined>>> {
  const params = new URLSearchParams({ limit: String(PAGE) });
  if (cursor !== null) params.set("cursor", cursor);
  const r = await requestPage(
    `/account/notices?${params.toString()}`,
    // bound: the request sends limit=PAGE and the server returns at most the limit (apps/cadence_web/lib/cadence_web/console/platform/account_notice_controller.ex:19)
    d.object({ notices: d.array(noticeReader, PAGE) }),
    { signal },
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.value.notices, next: r.value.nextCursor, meta: undefined },
  };
}

export function markNoticeRead(id: string): Promise<ApiResult<Notice>> {
  return request(`/account/notices/${encodeURIComponent(id)}/read`, noticeReader, {
    method: "POST",
    body: {},
  });
}
