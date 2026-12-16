defmodule Cadence.Control.ContactsSupervisor.Composition do
  @moduledoc """
  What `Cadence.Control.ContactsSupervisor` needs to start: Contacts' process namespace, the
  settings of the contact scheduler (per mission and global safety) and of the provider
  reservation reconciler, and three values passed down: the mission control namespace the
  settlers register in (`:mission_process_namespace`, Fleet's) and the runtime's process namespace
  and uplink session policy (`:runtime_process_namespace`, `:uplink_session_policy`, Mission
  runtime's).

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones.
  """

  alias Cadence.Control.ContactsSupervisor.ProcessNamespace
  alias Cadence.Control.FleetSupervisor.ProcessNamespace, as: FleetProcessNamespace
  alias Cadence.MissionRuntime.ProcessNamespace, as: RuntimeProcessNamespace

  @enforce_keys [
    :process_namespace,
    :mission_process_namespace,
    :runtime_process_namespace,
    :uplink_session_policy,
    :contact_scheduler_config,
    :contact_scheduler_global_safety_config,
    :provider_reservation_reconciler_config
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{}

  @doc "Builds the Contacts composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    %__MODULE__{
      process_namespace:
        Keyword.get_lazy(opts, :contacts_process_namespace, &ProcessNamespace.default/0),
      mission_process_namespace:
        Keyword.get_lazy(opts, :mission_process_namespace, &FleetProcessNamespace.default/0),
      runtime_process_namespace:
        Keyword.get_lazy(opts, :runtime_process_namespace, &RuntimeProcessNamespace.default/0),
      uplink_session_policy:
        Keyword.get(
          opts,
          :uplink_session_policy,
          Cadence.MissionRuntime.Engine.Contracts.SessionQualification
        ),
      contact_scheduler_config: Keyword.get(opts, :contact_scheduler_config, []),
      contact_scheduler_global_safety_config:
        Keyword.get(opts, :contact_scheduler_global_safety_config, []),
      provider_reservation_reconciler_config:
        Keyword.get(opts, :provider_reservation_reconciler_config, [])
    }
  end

  @doc """
  Captures the production Contacts composition from application config. Explicit options replace
  captured values and are intended for tests and alternate roots.
  """
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    [
      uplink_session_policy:
        Application.get_env(
          :cadence_mission_runtime,
          :uplink_session_policy,
          Cadence.MissionRuntime.Engine.Contracts.SessionQualification
        ),
      contact_scheduler_config: Application.get_env(:cadence_control, :contact_scheduler, []),
      contact_scheduler_global_safety_config:
        Application.get_env(:cadence_control, :contact_scheduler_global_safety, []),
      provider_reservation_reconciler_config:
        Application.get_env(:cadence_control, :provider_reservation_reconciler, [])
    ]
    |> Keyword.merge(opts)
    |> new!()
  end

  @doc """
  The options the contact scheduler gets as a mission process (`Cadence.Control.Schedule.MissionProcess`):
  whether it runs and its settings.
  """
  @spec mission_process_opts(t()) :: keyword()
  def mission_process_opts(%__MODULE__{contact_scheduler_config: config}) do
    [
      start_contact_scheduler?: Keyword.get(config, :enabled, true) == true,
      contact_scheduler_opts: Keyword.delete(config, :enabled)
    ]
  end
end
