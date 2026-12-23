---
title: How-To Guides
tags: [how-to, developer, operations, tooling]
status: active
created: 2026-04-03
updated: 2026-12-18
---

# How-To Guides

These guides are practical, task-oriented companions to the
[Developer Architecture Guide](../developer-architecture-guide.md).

Use the architecture guide when you need to understand how the system is laid
out. Use these guides when you need to accomplish a specific task.

## Common Developer Workflows

- [Run the Local Development Loop](run-the-local-development-loop.md)
- [Run the Dashboard and Ops Demo](run-dashboard-ops-demo.md)
- [Run the Reflect Orbital Constellation Demo](run-reflect-orbital-demo.md)
- [Inspect Uplink Session Readiness](inspect-uplink-session-readiness.md)
- [Resolve Uncertain Provider Effects](resolve-uncertain-provider-effects.md)
- [Run the OrbStack Chaos Lab](run-chaos-lab.md)
- [Manage Dashboards as Code](manage-dashboards-as-code.md)
- [Profile Cadence Telemetry Ingress](profile-cadence-telemetry-ingress.md)
- [Benchmark Simulator Throughput Against a Dumb Sink](benchmark-simulator-throughput.md)
- [Run the Crawler](run-the-crawler.md) — visit every console route, judge it against the QA targets, register known findings.
- [Aged Snapshots and Timing Sweeps](aged-snapshots-and-timing-sweeps.md) — build and restore 30 days of history, time every endpoint on it.
- [Find Slow SQL with Statement Stats](find-slow-sql-with-statement-stats.md) — `pg_stat_statements` reports and attributing one route.

## Contribution Guides

- [Understand the Runtime Substrate and Capabilities](understand-the-runtime-substrate-and-capabilities.md)
- [Add a Product Application or Typed Extension](add-a-product-application-or-typed-extension.md)
- [Add a Capability Family](add-a-capability-family.md)
- [Add a Provider Adapter](add-a-provider-adapter.md)
- [Add an Archive Backend](add-an-archive-backend.md)
- [Decide Where New Data Belongs](decide-where-data-belongs.md)

## Reference and Operations

- [Configuration Reference](configuration-reference.md)
- [Local Observability Stack](local-observability-stack.md) — Grafana, Tempo, Loki, Mimir, Faro, and the QA dashboards.
- [QA Strategy](../qa/strategy.md) — which instrument catches which problem, the targets, how to measure.
- [Archive Backlog and Backpressure](archive-backlog-and-backpressure.md)
- [BEAM-Native Improvement Inventory](beam-native-improvement-inventory.md)

## Provider Integration

- [Plan Contacts from Requirements](plan-contacts-from-requirements.md)
- [Simulator Provider Integration Flow](../simulator_provider_integration_flow.md)

The integration guide follows the same provider configuration and contact
scheduling boundary used by external ground-station providers.

- [Reconcile prepared physical sends](reconcile-prepared-sends.md) — audit exact-frame evidence while preserving recovery holds.
