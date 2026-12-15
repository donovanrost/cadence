defmodule Cadence.RootComposition do
  @moduledoc """
  The node's composition: the four layer compositions and the job handlers the layers declare.

  Each layer owns its own composition value (`Cadence.Platform.Composition`,
  `Cadence.Data.Composition`, `Cadence.Control.Composition`, `Cadence.Reads.Composition`) and its
  root supervisor takes only that value. This module builds the four in dependency order and
  passes what a layer needs from the ones below: the event bus from Platform to everyone, Data's
  runtime namespace and session policy to Control, Data's telemetry policies to Reads. Only
  `Cadence.Application` (and the tests of this composition) use it; no layer references it.

  `from_application/1` captures the production values from application config. Explicit options
  (the layers' own option names) replace captured values and are intended for tests and alternate
  roots, which should provide existing atoms for every registered process and unique backend
  addresses or storage paths.
  """

  alias Cadence.Control.Composition, as: ControlComposition
  alias Cadence.Data.Composition, as: DataComposition
  alias Cadence.Platform.Composition, as: PlatformComposition
  alias Cadence.Platform.Jobs.Runner, as: JobRunner
  alias Cadence.Reads.Composition, as: ReadsComposition

  # Each layer's own key, in dependency order: an extracted layer's under its own application.
  @layer_job_handler_keys [
    {:cadence_management, :job_handlers},
    {:cadence_data, :job_handlers},
    {:cadence_control, :job_handlers},
    {:cadence_reads, :job_handlers}
  ]

  @enforce_keys [:platform, :data, :control, :reads]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          platform: PlatformComposition.t(),
          data: DataComposition.t(),
          control: ControlComposition.t(),
          reads: ReadsComposition.t()
        }

  @doc """
  Builds the node composition without reading application configuration.
  """
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts), do: build(opts, &layer_new/2)

  @doc """
  Captures the production node composition from application config; explicit options replace
  captured values.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts), do: build(opts, &layer_from_application/2)

  @doc """
  The durable job handlers of the node, by job type. Each layer declares its own under its own key
  (`config :cadence_management, :job_handlers`, `config :cadence_data, :job_handlers`,
  `config :cadence_control, :job_handlers`, `config :cadence_reads, :job_handlers`); they are merged in dependency order. `Cadence.Platform.Jobs.Runner`
  routes by this map.
  """
  @spec job_handlers() :: %{optional(atom()) => JobRunner.handler()}
  def job_handlers do
    Enum.reduce(@layer_job_handler_keys, %{}, fn {app, key}, handlers ->
      Map.merge(handlers, Application.get_env(app, key, %{}))
    end)
  end

  @doc "A `Cadence.Platform.Jobs.Runner` over `job_handlers/0`, for a caller that runs jobs in-process."
  @spec job_runner() :: JobRunner.t()
  def job_runner, do: JobRunner.new(job_handlers())

  defp build(opts, builder) do
    platform = builder.(PlatformComposition, opts)
    event_bus_opts = Keyword.put(opts, :event_bus, platform.event_bus)

    data = builder.(DataComposition, event_bus_opts)

    control =
      builder.(
        ControlComposition,
        Keyword.merge(event_bus_opts,
          runtime_process_namespace: data.runtime_process_namespace,
          uplink_session_policy: data.uplink_session_policy
        )
      )

    telemetry = DataComposition.plugin_policy(data, Cadence.Data.Telemetry.Runtime.Plugin)

    reads =
      builder.(
        ReadsComposition,
        Keyword.merge(event_bus_opts,
          current_value_store_policy: telemetry.current_value_store_policy,
          telemetry_storage_policy: telemetry.telemetry_storage_policy,
          history_store_policy: telemetry.history_store_policy
        )
      )

    %__MODULE__{platform: platform, data: data, control: control, reads: reads}
  end

  defp layer_new(layer, opts), do: layer.new!(opts)
  defp layer_from_application(layer, opts), do: layer.from_application(opts)
end
