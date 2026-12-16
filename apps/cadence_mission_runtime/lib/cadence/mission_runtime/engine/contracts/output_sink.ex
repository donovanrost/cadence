defmodule Cadence.MissionRuntime.Engine.Contracts.OutputSink do
  @moduledoc """
  What an area does with the Mission runtime's outputs when a batch is persisted (ADR-026
  section 3). The engine names no sink: a runtime plug-in lists its sinks (`output_sinks/0` of
  `Cadence.MissionRuntime.Engine.Contracts.Plugin`), and `Cadence.MissionRuntime.Engine.Sinks` runs them.

  A batch goes through the sinks in plug-in order. Each `persist/4` receives what the sinks before
  it returned in `persisted` (a map the sinks agree on, for instance the telemetry sink hands the
  source watermarks it derived to the watermark sink) and returns it, extended. The first error
  stops the batch. When every sink has persisted, `publish/3` runs for each sink in the same
  order: a sink announces facts there, so nothing is announced before every sink has done its
  writing (the source-watermark merge, for one, precedes the observation facts).

    * `init/1`: captures the sink's state from the plug-in's composed policy, once, when the
      runtime is composed.
    * `accepts?/1`: whether the sink consumes an engine output. An output no sink accepts is
      `{:unsupported_output, output}`, before anything is written. Default: no.
    * `annotate/1`: facts the sink derives for a result when the engine builds it (the engine
      stores them in the result under the keys the sink returns).
    * `persist/4`: persists the prepared results of a batch.
    * `publish/3`: announces what `persist/4` wrote.
    * `hot_path?/1`, `record_hot_path/3`: make a batch's outputs visible before the journal-backed
      persistence has run (ingress executors, one evidence at a time). `ctx` carries the
      `:raw_evidence` and the `:organization_id`.
    * `partition_started/2`: a partition owner has recovered and begins to run; the sink may start
      work that makes its outputs ready (telemetry seeds the current values). `ctx` carries
      `:mission_id`, `:organization_id`, `:partition_key`, `:persist_runtime_records?` and the
      `:opts` the owner was started with for it. Best effort: it must not delay the start.
    * `recovered_monitoring_states/4`: the active alarm states a recovering partition seeds its
      monitoring policies from, as `{mission_id, spacecraft_id, policy_id, effective_state}`. The
      first sink that implements it answers.
  """

  @type state :: term()
  @type prepared :: map()
  @type persisted :: map()

  @callback init(plugin_policy :: map()) :: state()
  @callback accepts?(output :: term()) :: boolean()
  @callback annotate(ctx :: %{plans: term(), result: term()}) :: map()
  @callback persist(state(), [prepared()], opts :: keyword(), persisted()) ::
              {:ok, persisted()} | {:error, term()}
  @callback publish(state(), opts :: keyword(), persisted()) :: :ok
  @callback hot_path?(state()) :: boolean()
  @callback record_hot_path(state(), ctx :: map(), outputs :: [term()]) ::
              :ok | {:error, term()}

  @callback partition_started(state(), ctx :: map()) :: :ok
  @callback recovered_monitoring_states(
              state(),
              mission_id :: String.t(),
              policy_ids :: [String.t()],
              effective_states :: [String.t()]
            ) :: [{String.t(), String.t() | nil, String.t(), String.t()}]

  @optional_callbacks accepts?: 1,
                      partition_started: 2,
                      recovered_monitoring_states: 4,
                      annotate: 1,
                      publish: 3,
                      hot_path?: 1,
                      record_hot_path: 3
end
