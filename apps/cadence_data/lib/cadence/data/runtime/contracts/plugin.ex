defmodule Cadence.Data.Runtime.Contracts.Plugin do
  @moduledoc """
  What an area's runtime feature contributes to the Mission runtime (ADR-026 section 3). The
  engine names no area: the deployment lists the plug-in modules in
  `config :cadence_data, :runtime_plugins` (in `Cadence.Data.Runtime.Plugins`), and the engine
  asks each one.

    * `families/0`: the capability families (`family key => module`) it provides. A key two
      plug-ins provide is a boot error.

  The list's order is the order every ordered contribution runs in.
  """

  @callback families() :: %{optional(atom()) => module()}

  @optional_callbacks families: 0
end
