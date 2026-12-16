# Cadence Attention

`apps/cadence_attention` (OTP app `:cadence_attention`, namespace `Cadence.Attention`).

What needs an operator: the issue contract every area contributes to, ranking and grouping by cause, acknowledge, resolve and retry. It names no source; areas register their sources and actors.

## Features

Each is `Cadence.Attention.<Feature>`, reached only through its top module and its `Contracts.*` modules. The role (ADR-026 section 3) is the one declared in `apps/cadence_platform/priv/architecture/area_map.exs`.

- **platform** (1): `Issues`

## Contracts

Features with `Contracts.*` modules (the values and behaviours other areas may name): `Issues`.

## Registered contributions

Registered lists this area reads (`config :cadence_attention`), and the modules registered in them:

- `:attention_sources`: 26 modules (Commanding 3, ContactPlanning 1, Contacts 13, Fleet 3, GroundNetwork 1, Telemetry 3, Workspace 2)
- `:attention_actors`: `Cadence.Contacts.Settlement.AttentionActions`, `Cadence.Contacts.Execution.RuntimeAttentionActions`, `Cadence.Commanding.CommandGroups.AttentionActions`
- `:attention_directory`: `Cadence.Workspace.FleetStatus.Members`

## Schema

No tables of its own.

## Dependencies

Platform only.
Packages: `cadence_catalog`.

Direction is ADR-026 section 2, enforced by Mix and `mix cadence.architecture.check`. Tests: `mix test.attention` from the repo root, or `mix test` in this app.
