import {
  decoders as d,
  detailsOf,
  isError,
  isKnown,
  type ApiError,
  type Decoded,
  type Unrecognized,
} from "@/api";
import {
  choice,
  delivery,
  deliveryAuths,
  providerErrorPaths,
  codeReader,
  egressCodes,
} from "./api.ts";
export type ProviderChoice = Decoded<typeof choice>;
export type DeliveryAuth = (typeof deliveryAuths)[number];
export type DeliveryChoice = Decoded<typeof delivery>;
export const egressReady = (c: DeliveryChoice) => c.egress_addresses_ready;
export const EGRESS_NOT_READY = "the provider hasn't given the addresses it connects from";
type EgressCode = (typeof egressCodes)[number];
const egressWords: Readonly<Record<EgressCode, string>> = {
  provider_egress_addresses_missing:
    "The provider hasn't given the addresses it connects from in this delivery profile, so Cadence can't listen for it. Ask the provider to add them.",
  provider_egress_addresses_too_broad:
    "This delivery profile's source addresses allow every address, so Cadence can't listen for it. Ask the provider to narrow them.",
  provider_egress_addresses_invalid:
    "This delivery profile's source addresses aren't IP addresses or CIDR ranges, so Cadence can't listen for it. Ask the provider to correct them.",
};

/** A field error's words: a coded one's own, else derive's sentence as written. */
export function errorWords(
  e: Readonly<{ message: string; code?: EgressCode | Unrecognized | null | undefined }>,
): string {
  return e.code && isKnown(e.code) ? egressWords[e.code] : e.message;
}

/** A refused stage's details (`invalid_op`), read for the delivery's coded egress refusal. */
const stageDetails = d.object({
  // bound: derive reports at most one error or row per setting of the transport kind, a schema fixed in code (apps/cadence_ground_network/lib/cadence/ground_network/comms/transport_kinds)
  errors: d.array(
    d.object({
      /** Only the delivery's path matters here; any other reads as unrecognized. */
      path: d.nullable(d.knownText(["delivery_profile_ref"] as const)),
      // free-text: the kind's refusal sentence, shown as written.
      message: d.string,
      code: codeReader,
    }),
    200,
  ),
});

/** A refused stage's coded egress error on the delivery, in words; null when there's none. */
export function stageEgressRefusal(error: ApiError): string | null {
  if (!isError(error, "invalid_op")) return null;
  const hit = detailsOf(error, stageDetails)?.errors.find(
    (e) => e.path !== null && isKnown(e.path) && e.code && isKnown(e.code),
  );
  return hit ? errorWords(hit) : null;
}
export type ProviderErrorPath = (typeof providerErrorPaths)[number];
