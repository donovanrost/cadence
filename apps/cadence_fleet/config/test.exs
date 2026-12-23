import Config

# QA-2103: `ConfigurationLock.read/2` opens a repeatable-read, read-only transaction. A test runs
# inside the sandbox's transaction, where Postgres refuses to change the isolation level, so a test
# gets the read-only mark only; the test of the isolation itself checks out its own connection.
config :cadence_fleet, :configuration_read_isolation, false

# #447: a binding set that cannot be stored as membership falls back to rows in production, with
# an error log and a count; under test it raises, so no suite passes through a fallback unseen. The
# tests of the fallback itself turn this off for their own run.
config :cadence_fleet, :binding_set_storage_raise_on_fallback, true

# #447: every binding set a test persists is read back and compared with its rows-form expansion
# (the expansion before membership storage), in every path's suite.
config :cadence_fleet,
       :binding_set_storage_verifier,
       Cadence.TestSupport.BindingSetEquivalence

# Ports a layer reads but a higher layer implements (DEC-SP-4): this app's tests name test doubles.
# The root's config names the real catalog and the full vocabulary list after this one.
config :cadence_platform, :extension_ports, Cadence.Platform.TestPorts

# The hook a tightening of the approval setting runs: Contact planning suspends automation grants
# (registered where that feature is), so this app's tests name a double that suspends nothing.
config :cadence_fleet, :approval_tightening, Cadence.TestSupport.ApprovalTighteningDouble

# Boot recovery of missions never runs in the test tree (the root application starts it, after
# every area's processes).
config :cadence_fleet, :mission_control, start_mission_recovery?: false

# The Fleet area's own operational event vocabularies (Cadence.Platform.OperationalEvents.Contracts.Vocabulary).
config :cadence_platform,
  operational_event_vocabularies: [
    Cadence.Models.Catalog.Contracts.OperationalEvents,
    Cadence.Fleet.ActivationGenerations.Contracts.OperationalEvents
  ]
