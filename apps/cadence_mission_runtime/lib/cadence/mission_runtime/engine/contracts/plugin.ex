defmodule Cadence.MissionRuntime.Engine.Contracts.Plugin do
  @moduledoc """
  What an area's runtime feature contributes to the Mission runtime (ADR-026 section 3). The
  engine names no area: the deployment lists the plug-in modules in
  `config :cadence_data, :runtime_plugins` (in `Cadence.MissionRuntime.Engine.Plugins`), and the engine
  asks each one.

    * `families/0`: the capability families (`family key => module`) it provides. A key two
      plug-ins provide is a boot error.
    * `compose/2`: the plug-in's policy, captured when the runtime is composed, from the
      composition options (the same keys a test passes) and the `shared` values (`:event_bus`,
      `:ingress_archive_policy`, `:record_archive_policy`). It may raise at boot. The result is
      handed back to `output_sinks/0`'s `init/1` and to `children/2`.
    * `output_sinks/0`: the modules implementing
      `Cadence.MissionRuntime.Engine.Contracts.OutputSink` that persist the engine's outputs, in the
      order they run.
    * `children/2`: processes the plug-in contributes, by `group`: `:node` (the Data tree, first
      and last to stop), `:observers` and `:backends` (the runtime's resource children, before
      and after the archives) and `:maintenance` (after the retention sweepers). Entries that are
      `nil` are dropped.
    * `retention_rules/0`: the retention rules the Data tree sweeps for the plug-in's tables.

  The list's order is the order every ordered contribution runs in.
  """

  @type group :: :node | :observers | :backends | :maintenance

  @callback families() :: %{optional(atom()) => module()}
  @callback compose(opts :: keyword(), shared :: map()) :: map()
  @callback output_sinks() :: [module()]
  @callback children(group(), plugin_policy :: map()) :: [
              Supervisor.child_spec() | module() | {module(), term()} | nil
            ]
  @callback retention_rules() :: [module()]

  @optional_callbacks families: 0,
                      compose: 2,
                      output_sinks: 0,
                      children: 2,
                      retention_rules: 0
end
