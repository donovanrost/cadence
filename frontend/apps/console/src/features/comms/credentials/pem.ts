/**
 * #1105: what the console checks of a pasted or uploaded signing request before it's sent. These
 * are hints; the server verifies the CSR (setup.md). A private key is refused here and never
 * sent: the provider keeps it (console's rule: never show or log a private key).
 */

/** A file over this isn't a CSR; it isn't read. */
export const CSR_MAX_BYTES = 64 * 1024;

const PRIVATE_KEY = /-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----/;
const CSR =
  /-----BEGIN (?:NEW )?CERTIFICATE REQUEST-----[\s\S]+-----END (?:NEW )?CERTIFICATE REQUEST-----/;

export type CsrCheck =
  | Readonly<{ ok: true; pem: string }>
  | Readonly<{ ok: false; reason: "empty" | "private_key" | "not_csr" }>;

/** The CSR to send, trimmed; or why this text can't be sent. */
export function checkCsr(text: string): CsrCheck {
  const pem = text.trim();
  if (pem === "") return { ok: false, reason: "empty" };
  if (PRIVATE_KEY.test(pem)) return { ok: false, reason: "private_key" };
  if (!CSR.test(pem)) return { ok: false, reason: "not_csr" };
  return { ok: true, pem };
}

export const CSR_WORDS: Readonly<Record<"empty" | "private_key" | "not_csr", string>> = {
  empty: "Paste or upload the provider's certificate signing request first.",
  private_key:
    "That's a private key. It was cleared and not sent. Paste the certificate signing request instead: the private key stays with the provider.",
  not_csr:
    "That isn't a certificate signing request. It starts with -----BEGIN CERTIFICATE REQUEST-----.",
};

/** A `download` link's href for a PEM; held in the page only, never stored. */
export function pemHref(pem: string): string {
  return `data:application/x-pem-file;charset=utf-8,${encodeURIComponent(pem)}`;
}
