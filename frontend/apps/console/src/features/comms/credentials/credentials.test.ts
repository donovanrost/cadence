import { describe, expect, it } from "vite-plus/test";
import type { ApiError } from "@/api/index.ts";
import { invalidReasons, type Generation } from "./api.ts";
import { checkCsr } from "./pem.ts";
import { credentialFailure, generationView, rotateConsequence } from "./words.ts";

const NOW = Date.parse("2026-12-01T12:00:00Z");
const DAY = 86_400_000;
const gen = (over: Partial<Generation>): Generation => ({
  generation: 2,
  fingerprint: "a".repeat(64),
  state: "current",
  expires_at: new Date(NOW + 20 * DAY).toISOString(),
  overlap_ends_at: null,
  revoked_at: null,
  within_acceptance_window: true,
  ...over,
});

describe("generationView (#1105): mark + word for what the listener does now", () => {
  it("reads current, close to expiry, expired, overlapping, ended, revoked and unknown", () => {
    const v = (g: Generation) => generationView(g, NOW);
    expect(v(gen({}))).toEqual({ state: "nominal", word: "In use" });
    expect(v(gen({ expires_at: new Date(NOW + 3 * DAY).toISOString() }))).toEqual({
      state: "caution",
      word: "In use · rotate soon",
    });
    expect(v(gen({ within_acceptance_window: false }))).toEqual({ state: "crit", word: "Expired" });
    expect(v(gen({ state: "previous", overlap_ends_at: "2026-12-02T09:30:00Z" }))).toEqual({
      state: "caution",
      word: "Still accepted until 12-02 09:30Z",
    });
    expect(v(gen({ state: "previous", within_acceptance_window: false }))).toEqual({
      state: "off",
      word: "No longer accepted",
    });
    expect(
      v(
        gen({
          state: "revoked",
          revoked_at: "2026-11-30T08:00:00Z",
          within_acceptance_window: false,
        }),
      ),
    ).toEqual({ state: "off", word: "Revoked 11-30 08:00Z" });
    expect(v(gen({ state: { unrecognized: "suspended" } }))).toEqual({
      state: "neutral",
      word: "Suspended",
    });
  });
});

describe("rotateConsequence", () => {
  it("says up front that a compromise rotation revokes both outgoing certificates", () => {
    expect(rotateConsequence("suspected_compromise")).toMatch(/revokes both certificates/);
    expect(rotateConsequence("scheduled_rotation")).toMatch(/stays accepted for up to 24 hours/);
  });
});

const invalid = (reason?: string): ApiError => ({
  kind: "invalid",
  code: "invalid_params",
  message: "Invalid parameters.",
  details: reason ? { reason } : undefined,
});

describe("credentialFailure (#1105): every refusal code in words", () => {
  it("words each 422 reason on its own", () => {
    const words = invalidReasons.map((r) => credentialFailure(invalid(r), "issue").sentence);
    expect(new Set(words).size).toBe(invalidReasons.length);
    expect(words.every((w) => !w.includes("couldn't accept that request"))).toBe(true);
    expect(credentialFailure(invalid("invalid_delivery_csr"), "issue").sentence).toMatch(
      /P-256, P-384, P-521 or RSA/,
    );
    expect(
      credentialFailure(invalid("delivery_auth_downgrade_required"), "issue").sentence,
    ).not.toMatch(/first/i);
  });

  it("reads a reason it doesn't know, or none, as a generic refusal", () => {
    expect(credentialFailure(invalid("invalid_new_thing"), "revoke").sentence).toBe(
      "Cadence couldn't accept that request. Nothing changed.",
    );
    expect(credentialFailure(invalid(), "revoke").sentence).toBe(
      "Cadence couldn't accept that request. Nothing changed.",
    );
  });

  it("re-reads on a conflict or a vanished credential, not on a 403", () => {
    const conflict: ApiError = {
      kind: "conflict",
      code: "version_conflict",
      message: "",
      details: null,
    };
    expect(credentialFailure(conflict, "rotate")).toEqual({
      sentence:
        "The credential changed since you opened it, so nothing was done. It has been read again.",
      reread: true,
    });
    const gone: ApiError = {
      kind: "not_found",
      code: "delivery_credential_not_found",
      message: "",
    };
    expect(credentialFailure(gone, "revoke").reread).toBe(true);
    const forbidden: ApiError = { kind: "forbidden", code: "forbidden", message: "" };
    expect(credentialFailure(forbidden, "issue")).toEqual({
      sentence:
        "Only an organization admin can change this transport's delivery credentials. Nothing changed.",
      reread: false,
    });
  });

  it("says the issuer isn't set up, and that a dropped answer is unclear", () => {
    const issuer: ApiError = {
      kind: "unavailable",
      status: 503,
      message: "",
      serverCode: "delivery_issuer_unavailable",
    };
    expect(credentialFailure(issuer, "issue").sentence).toMatch(/issuing certificate isn't set up/);
    const dropped: ApiError = { kind: "unavailable", status: 0, message: "" };
    expect(credentialFailure(dropped, "revoke")).toEqual({
      sentence:
        "It isn't clear whether anything was revoked. The credential has been read again: check it before trying again.",
      reread: true,
    });
    expect(credentialFailure({ kind: "malformed", message: "" }, "issue").sentence).toMatch(
      /certificates couldn't be shown/,
    );
  });
});

const CSR = "-----BEGIN CERTIFICATE REQUEST-----\nMIIB\n-----END CERTIFICATE REQUEST-----";

/**
 * PEM-shaped fixtures for checkCsr's private-key refusal. They carry no key material (the body is
 * one placeholder line); they're assembled from a label at run time so no source line is a
 * private-key block, which the repository's secret scan rejects in every commit.
 */
const pem = (label: string, body = "x") =>
  `-----BEGIN ${label}-----\n${body}\n-----END ${label}-----`;

describe("checkCsr (#1105): a private key is never sent", () => {
  it("takes a CSR, trimmed", () => {
    expect(checkCsr(`\n${CSR}\n`)).toEqual({ ok: true, pem: CSR });
  });
  it.each([
    pem("PRIVATE KEY"),
    pem("EC PRIVATE KEY"),
    pem("RSA PRIVATE KEY"),
    pem("ENCRYPTED PRIVATE KEY"),
    `${CSR}\n${pem("PRIVATE KEY")}`,
  ])("refuses text holding a private key: %#", (text) => {
    expect(checkCsr(text)).toEqual({ ok: false, reason: "private_key" });
  });
  it("refuses empty text and text that isn't a CSR", () => {
    expect(checkCsr("  ")).toEqual({ ok: false, reason: "empty" });
    expect(checkCsr(pem("CERTIFICATE"))).toEqual({
      ok: false,
      reason: "not_csr",
    });
  });
});
