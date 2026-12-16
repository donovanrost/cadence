import Config

config :cadence_control,
       :opportunity_capability_secret,
       "cadence-dev-opportunity-capability-secret-2026"

# Provider HTTP calls refuse private and reserved networks (OutboundGuard, api-ops 11-15); this
# environment allows loopback only, for the local simulator. Production allows nothing extra.
config :cadence_control, :provider_outbound, allow: ["127.0.0.1/32", "::1/128"]
