defmodule Cadence.Control.Composition do
  @moduledoc """
  What `Cadence.Control.Supervisor` needs to start: Control's process namespaces, the fact
  consumers' options and the schedulers', reconciler's, ingestion's, dispatcher's and verifier's
  settings.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones. Three values
  come from the layers below and are passed in: `:event_bus` (Platform), and
  `:runtime_process_namespace` and `:uplink_session_policy` (Data). The root composition passes
  them from the Platform and Data compositions it built.
  """

  alias Cadence.Control.Commanding.ProcessNamespace, as: CommandProcessNamespace
  alias Cadence.Control.FleetSupervisor.ProcessNamespace, as: ControlProcessNamespace
  alias Cadence.Data.ProcessNamespace, as: RuntimeProcessNamespace

  @enforce_keys [
    :event_bus,
    :runtime_process_namespace,
    :control_process_namespace,
    :command_process_namespace,
    :control_contact_fact_consumer_opts,
    :control_runtime_fact_consumer_opts,
    :contact_scheduler_config,
    :contact_scheduler_global_safety_config,
    :provider_reservation_reconciler_config,
    :provider_event_ingestion_config,
    :command_dispatch_supervisor_enabled?,
    :command_dispatch_supervisor_child_opts,
    :command_verifier_scheduler_enabled?,
    :command_verifier_scheduler_child_opts,
    :data_source_probe_scheduler_config
  ]

  defstruct @enforce_keys ++ [:uplink_session_policy]

  @type t :: %__MODULE__{}

  @doc "Builds the Control composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, Cadence.Platform.EventBus)

    control_process_namespace =
      Keyword.get_lazy(opts, :control_process_namespace, &ControlProcessNamespace.default/0)

    command_process_namespace =
      Keyword.get_lazy(opts, :command_process_namespace, &CommandProcessNamespace.default/0)

    command_dispatcher_config = Keyword.get(opts, :command_dispatcher_config, [])

    command_dispatch_supervisor_child_opts =
      opts
      |> Keyword.get(
        :command_dispatch_supervisor_child_opts,
        Keyword.delete(command_dispatcher_config, :enabled)
      )
      |> Keyword.put(:process_namespace, command_process_namespace)

    command_verifier_scheduler_config =
      Keyword.get(opts, :command_verifier_scheduler_config, [])

    command_verifier_scheduler_child_opts =
      opts
      |> Keyword.get(
        :command_verifier_scheduler_child_opts,
        Keyword.delete(command_verifier_scheduler_config, :enabled)
      )
      |> Keyword.put(:process_namespace, command_process_namespace)
      |> Keyword.put(:name, command_process_namespace.verifier_scheduler)

    %__MODULE__{
      event_bus: event_bus,
      runtime_process_namespace:
        Keyword.get_lazy(opts, :runtime_process_namespace, &RuntimeProcessNamespace.default/0),
      uplink_session_policy:
        Keyword.get(
          opts,
          :uplink_session_policy,
          Cadence.Data.Runtime.Contracts.SessionQualification
        ),
      control_process_namespace: control_process_namespace,
      command_process_namespace: command_process_namespace,
      control_contact_fact_consumer_opts:
        opts
        |> consumer_opts(
          :control_contact_fact_consumer_opts,
          control_process_namespace.contact_fact_consumer,
          event_bus
        )
        |> Keyword.put(:name, control_process_namespace.contact_fact_consumer)
        |> Keyword.put(:process_namespace, command_process_namespace),
      control_runtime_fact_consumer_opts:
        opts
        |> consumer_opts(
          :control_runtime_fact_consumer_opts,
          control_process_namespace.runtime_fact_consumer,
          event_bus
        )
        |> Keyword.put(:name, control_process_namespace.runtime_fact_consumer)
        |> Keyword.put(:process_namespace, command_process_namespace),
      contact_scheduler_config: Keyword.get(opts, :contact_scheduler_config, []),
      contact_scheduler_global_safety_config:
        Keyword.get(opts, :contact_scheduler_global_safety_config, []),
      provider_reservation_reconciler_config:
        Keyword.get(opts, :provider_reservation_reconciler_config, []),
      provider_event_ingestion_config: Keyword.get(opts, :provider_event_ingestion_config, []),
      command_dispatch_supervisor_enabled?:
        Keyword.get(
          opts,
          :command_dispatch_supervisor_enabled?,
          Keyword.get(command_dispatcher_config, :enabled, true) == true
        ),
      command_dispatch_supervisor_child_opts: command_dispatch_supervisor_child_opts,
      command_verifier_scheduler_enabled?:
        Keyword.get(
          opts,
          :command_verifier_scheduler_enabled?,
          Keyword.get(command_verifier_scheduler_config, :enabled, true) == true
        ),
      command_verifier_scheduler_child_opts: command_verifier_scheduler_child_opts,
      data_source_probe_scheduler_config:
        Keyword.get(opts, :data_source_probe_scheduler_config, [])
    }
  end

  @doc """
  Captures the production Control composition from application config. Explicit options replace
  captured values and are intended for tests and alternate roots.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    contact_scheduler_config =
      case Keyword.fetch(opts, :contact_scheduler_config) do
        {:ok, config} ->
          config

        :error ->
          :cadence_control
          |> Application.get_env(:contact_scheduler, [])
          |> Keyword.merge(Keyword.get(opts, :contact_scheduler_opts, []))
          |> maybe_put_enabled(opts, :contact_scheduler_enabled?)
      end

    [
      uplink_session_policy:
        Application.get_env(
          :cadence_data,
          :uplink_session_policy,
          Cadence.Data.Runtime.Contracts.SessionQualification
        ),
      contact_scheduler_config: contact_scheduler_config,
      contact_scheduler_global_safety_config:
        Application.get_env(:cadence_control, :contact_scheduler_global_safety, []),
      provider_reservation_reconciler_config:
        Application.get_env(:cadence_control, :provider_reservation_reconciler, []),
      provider_event_ingestion_config:
        Application.get_env(:cadence_control, :provider_event_ingestion, []),
      command_dispatcher_config: Application.get_env(:cadence_control, :command_dispatcher, []),
      command_verifier_scheduler_config:
        Application.get_env(:cadence_control, :command_verifier_scheduler, []),
      data_source_probe_scheduler_config:
        Application.get_env(:cadence_control, :data_source_probe_scheduler, [])
    ]
    |> Keyword.merge(opts)
    |> new!()
  end

  defp consumer_opts(opts, key, default_name, event_bus) do
    opts
    |> Keyword.get(key, [])
    |> Keyword.put_new(:name, default_name)
    |> Keyword.put(:event_bus, event_bus)
  end

  defp maybe_put_enabled(config, opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, enabled?} -> Keyword.put(config, :enabled, enabled?)
      :error -> config
    end
  end
end
