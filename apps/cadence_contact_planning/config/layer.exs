import Config

# The Contact planning area's own configuration. Platform's and the areas below it are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file never
# imports the one below. The area runs no processes and has no durable job handlers.

# #499: a tightening of a mission's approval setting suspends grants approved by one person. Fleet
# reads the port (`config :cadence_fleet`), Contact planning implements it, so the registration is
# set where the planes import this file and in the root's composition block.
config :cadence_fleet,
  approval_tightening: Cadence.ContactPlanning.PlanningPolicies.GrantSuspension

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
