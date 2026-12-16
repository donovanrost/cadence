defmodule Cadence.Control.CommandingSupervisor.Composition do
  @moduledoc """
  What `Cadence.Control.CommandingSupervisor` needs to start: Commanding's process namespace (the
  dispatch tree, the verifier scheduler and the two fact consumers), the fact consumers' options
  and the dispatcher's and verifier's settings.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones. The event bus
  comes from Platform and is passed in by the root composition.
  """

  alias Cadence.Control.Commanding.ProcessNamespace

  @enforce_keys [
    :event_bus,
    :command_process_namespace,
    :control_contact_fact_consumer_opts,
    :control_runtime_fact_consumer_opts,
    :command_dispatch_supervisor_enabled?,
    :command_dispatch_supervisor_child_opts,
    :command_verifier_scheduler_enabled?,
    :command_verifier_scheduler_child_opts
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{}

  @doc "Builds the Commanding composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    event_bus = Keyword.get(opts, :event_bus, Cadence.Platform.EventBus)

    command_process_namespace =
      Keyword.get_lazy(opts, :command_process_namespace, &ProcessNamespace.default/0)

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
      command_process_namespace: command_process_namespace,
      control_contact_fact_consumer_opts:
        opts
        |> consumer_opts(
          :control_contact_fact_consumer_opts,
          command_process_namespace.contact_fact_consumer,
          event_bus
        )
        |> Keyword.put(:name, command_process_namespace.contact_fact_consumer)
        |> Keyword.put(:process_namespace, command_process_namespace),
      control_runtime_fact_consumer_opts:
        opts
        |> consumer_opts(
          :control_runtime_fact_consumer_opts,
          command_process_namespace.runtime_fact_consumer,
          event_bus
        )
        |> Keyword.put(:name, command_process_namespace.runtime_fact_consumer)
        |> Keyword.put(:process_namespace, command_process_namespace),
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
      command_verifier_scheduler_child_opts: command_verifier_scheduler_child_opts
    }
  end

  @doc """
  Captures the production Commanding composition from application config. Explicit options replace
  captured values and are intended for tests and alternate roots.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    [
      command_dispatcher_config: Application.get_env(:cadence_control, :command_dispatcher, []),
      command_verifier_scheduler_config:
        Application.get_env(:cadence_control, :command_verifier_scheduler, [])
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
end
