# Cadence

Cadence is a monorepo poncho coordinated by a code-free Elixir Workspace root.
Each application and package owns its Mix build, dependencies, lockfile, and
configuration boundary.

## Layout

- `apps/cadence` - core domain, persistence, and runtime application
- `apps/cadence_web` - Phoenix boundary and Cadence server composition root
- `apps/cadence_simulator` - independently runnable external provider simulator
- `packages/cadence_catalog` - catalog and Mission Model compiler package
- `packages/cadence_boundary` - stable ids, content digests and fingerprints for values crossing a boundary
- `packages/cadence_semantics` - pure semantic, monitoring and derived-telemetry evaluation
- `packages/cadence_capabilities` - capability definitions and dispatch value types
- `packages/cadence_flight_types` - data-source, raw-evidence and provider vocabulary shared by management and data
- `packages/ccsds` - standalone-ready CCSDS protocol package
- `packages/xtce` - standalone XTCE 1.3 parsing and schema-validation package
- `packages/sgp4` - dependency-free near-earth SGP4 and station pass search

## Documentation

- [Developer Architecture Guide](docs/developer-architecture-guide.md) - current implementation shape, storage tiers, runtime boundaries, and local development workflow
- [CCSDS Library Gap Assessment](docs/ccsds-library-gap-assessment.md) - implemented protocol subset, remaining standards gaps, and recommended sequencing
- [How-To Guides](docs/how-to/_index.md) - practical workflows for local development, profiling, and benchmarking
- [OrbStack Chaos Lab](docs/how-to/run-chaos-lab.md) - release images, a 500-spacecraft tenant, replica failures, and rolling-delivery experiments
- [Architecture Decision Records](docs/decisions/_index.md) - accepted architectural decisions for the redesigned system
- [Simulator Provider Contract v1](docs/architecture/simulator-provider-contract-v1.md) - the simulator's external HTTP contract and the semantics Cadence's provider adapters consume
- [Simulator Provider Integration Flow](docs/simulator_provider_integration_flow.md) - configure the simulator through Cadence's ordinary provider boundary
