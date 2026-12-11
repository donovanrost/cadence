import type { MissionId } from "@/api/index.ts";
import { request, type ApiResult } from "@/api/index.ts";
import {
  reservationReader,
  type Reservation,
  contactRecordReader,
  type ContactRecord,
} from "../records.ts";

export function fetchReservation(
  missionId: MissionId,
  passId: string,
  auditCursor: string | null = null,
  signal?: AbortSignal,
): Promise<ApiResult<Reservation>> {
  const q = auditCursor ? `?audit_cursor=${encodeURIComponent(auditCursor)}` : "";
  return request(
    `/missions/${encodeURIComponent(missionId)}/passes/${encodeURIComponent(passId)}/reservation${q}`,
    reservationReader,
    signal ? { signal } : {},
  );
}

export function fetchContactRecord(
  missionId: MissionId,
  contactId: string,
  revisionsCursor: string | null = null,
  signal?: AbortSignal,
): Promise<ApiResult<ContactRecord>> {
  const q = revisionsCursor ? `?revisions_cursor=${encodeURIComponent(revisionsCursor)}` : "";
  return request(
    `/missions/${encodeURIComponent(missionId)}/contacts/${encodeURIComponent(contactId)}/record${q}`,
    contactRecordReader,
    signal ? { signal } : {},
  );
}
