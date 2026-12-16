# The strict ratchet (X0 design section 10.4): cross-area, role and cycle findings whose source
# area is listed here fail `mix cadence.architecture.check`; the others are information. Each
# extraction node adds its area as its last commit. AZ replaces this list with `--areas-strict`.
%{
  strict_areas: [
    :mission_runtime,
    :attention,
    :models,
    :fleet,
    :data_connections,
    :ground_network,
    :contacts,
    :contact_planning,
    :telemetry,
    :commanding,
    :workspace
  ]
}
