defmodule Cadence.Platform.Observability do
  @moduledoc """
  Operational observability setup for the Cadence domain application.

  Spacecraft telemetry belongs under `Cadence.Telemetry.Storage`; this module owns
  instrumentation that describes how the Cadence application itself behaves.
  """

  alias Cadence.Platform.Observability.AreaAttribution
  alias Cadence.Platform.Observability.LogExporter
  alias Cadence.Platform.Observability.Metrics.{Reporter, RuntimeSampler}
  alias Cadence.Platform.Observability.RepoTracing
  alias OpenTelemetry.{Ctx, Span}

  require Logger
  require OpenTelemetry.Tracer, as: Tracer

  @repo_event_prefix [:cadence, :repo]

  @doc "The name the metrics reporter runs under (what `record_metric/4` addresses by default)."
  @spec metrics_reporter() :: atom()
  def metrics_reporter, do: Reporter

  @doc "Reports one metric value to `reporter` (the metrics reporter's name or pid)."
  @spec record_metric(GenServer.server(), binary(), number(), map()) :: :ok
  def record_metric(reporter, name, value, attributes),
    do: Reporter.record(reporter, name, value, attributes)

  @doc """
  The `cadence.area` span value for the area named `name` (`"fleet"`, `"contact_planning"`, ...),
  or the visible `"unknown"`. The console edge uses it to attribute requests and channels.
  """
  @spec area_name(term()) :: String.t()
  def area_name(name), do: AreaAttribution.of_name(name)

  @doc "The area a SQL statement reads (`AreaAttribution.of_statement/1`), or `\"unknown\"`."
  @spec area_of_statement(term()) :: String.t()
  def area_of_statement(statement), do: AreaAttribution.of_statement(statement)

  @doc "The `cadence.area` value of a span whose area is not known."
  @spec unknown_area() :: String.t()
  def unknown_area, do: AreaAttribution.unknown()

  @doc "The area names, one per ADR-026 area (the values `cadence.area` takes besides `web`)."
  @spec area_names() :: [String.t()]
  def area_names, do: AreaAttribution.areas()

  @spec setup_repo_tracing() :: :ok
  def setup_repo_tracing do
    # Our handler, not OpentelemetryEcto's: the same spans, but its context lookup copied the
    # whole process dictionary on every query (RepoTracing, step 4, 11-15).
    case RepoTracing.setup(@repo_event_prefix, db_statement: :disabled) do
      :ok -> :ok
      {:error, :already_exists} -> :ok
    end
  end

  @spec log_exporter_child_spec() :: Supervisor.child_spec() | nil
  def log_exporter_child_spec do
    config = Application.get_env(:cadence_platform, :otel_logs, [])

    if Keyword.get(config, :enabled, false) and is_binary(config[:endpoint]) do
      Supervisor.child_spec({LogExporter, Keyword.delete(config, :enabled)}, id: LogExporter)
    end
  end

  @spec metrics_reporter_child_spec() :: Supervisor.child_spec() | nil
  def metrics_reporter_child_spec do
    config = Application.get_env(:cadence_platform, :otel_metrics, [])

    if Keyword.get(config, :enabled, false) and is_binary(config[:endpoint]) do
      Supervisor.child_spec({Reporter, Keyword.delete(config, :enabled)}, id: Reporter)
    end
  end

  @spec metrics_sampler_child_spec() :: Supervisor.child_spec() | nil
  def metrics_sampler_child_spec do
    metrics_config = Application.get_env(:cadence_platform, :otel_metrics, [])

    if Keyword.get(metrics_config, :enabled, false) do
      log_config = Application.get_env(:cadence_platform, :otel_logs, [])

      Supervisor.child_spec(
        {RuntimeSampler,
         interval_ms: Keyword.get(metrics_config, :sample_interval_ms, 10_000),
         log_max_queue: Keyword.get(log_config, :max_queue, 5_000)},
        id: RuntimeSampler
      )
    end
  end

  @spec with_span(binary(), map(), (-> result)) :: result when result: var
  def with_span(name, start_opts, fun)
      when is_binary(name) and is_map(start_opts) and is_function(fun, 0) do
    Tracer.with_span name, start_opts do
      fun.()
    end
  end

  @spec with_span(Ctx.t(), binary(), map(), (-> result)) :: result when result: var
  def with_span(parent_context, name, start_opts, fun)
      when is_binary(name) and is_map(start_opts) and is_function(fun, 0) do
    Tracer.with_span parent_context, name, start_opts do
      fun.()
    end
  end

  @spec with_root_span(binary(), map(), (-> result)) :: result when result: var
  def with_root_span(name, start_opts, fun)
      when is_binary(name) and is_map(start_opts) and is_function(fun, 0) do
    with_span(Ctx.new(), name, start_opts, fun)
  end

  @spec current_context() :: Ctx.t()
  def current_context, do: Ctx.get_current()

  @spec current_span_context() :: OpenTelemetry.span_ctx() | :undefined
  def current_span_context, do: Tracer.current_span_ctx()

  @spec links([term()]) :: [OpenTelemetry.link()]
  def links(span_contexts) when is_list(span_contexts) do
    span_contexts
    |> Enum.filter(&Span.is_valid/1)
    |> OpenTelemetry.links()
  end

  @spec set_attributes(map()) :: boolean()
  def set_attributes(attributes) when is_map(attributes) do
    Tracer.set_attributes(attributes)
  end

  @spec add_event(binary(), map()) :: boolean()
  def add_event(name, attributes \\ %{}) when is_binary(name) and is_map(attributes) do
    Tracer.add_event(name, attributes)
  end

  @spec log(Logger.level(), binary(), binary(), keyword()) :: :ok
  def log(level, event_name, message, metadata \\ [])
      when is_atom(level) and is_binary(event_name) and is_binary(message) and is_list(metadata) do
    Logger.log(level, message, [cadence_event: event_name] ++ compact_metadata(metadata))
  end

  @spec mark_ok() :: boolean()
  def mark_ok do
    _ = Tracer.set_attribute("cadence.outcome", "ok")
    Tracer.set_status(:ok)
  end

  @spec mark_error(binary()) :: boolean()
  def mark_error(operation) when is_binary(operation) do
    _ = Tracer.set_attribute("cadence.outcome", "error")
    Tracer.set_status(:error, operation)
  end

  @spec error_class(term()) :: binary()
  def error_class(reason) when is_atom(reason), do: Atom.to_string(reason)
  def error_class({reason, _detail}) when is_atom(reason), do: Atom.to_string(reason)
  def error_class(%{__struct__: module}) when is_atom(module), do: inspect(module)
  def error_class(_reason), do: "unknown"

  defp compact_metadata(metadata) do
    Enum.reject(metadata, fn {_key, value} -> is_nil(value) or value == "" end)
  end
end
