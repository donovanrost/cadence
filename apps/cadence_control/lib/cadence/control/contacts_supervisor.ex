defmodule Cadence.Control.ContactsSupervisor do
  @moduledoc """
  Contacts' processes: the settler supervisor (DECISIONS #71: ended contacts settle here, never in
  the contact scheduler), then, unless the root starts without shared resources, the global safety
  scheduler, the provider reservation reconciler, the uplink qualification (only when that session
  policy is configured, #44 D2) and the pass-results close-out.

  The per-mission contact scheduler is not started here: it is a registered mission process
  (`Cadence.Control.Schedule.MissionProcess`) inside Fleet's mission control tree.
  """

  use Supervisor

  alias Cadence.Control.ContactsSupervisor.Composition
  alias Cadence.Control.Settlement.ContactSettler

  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    %Composition{} = composition = Keyword.fetch!(opts, :composition)

    children =
      [
        {DynamicSupervisor,
         strategy: :one_for_one,
         name: ContactSettler.supervisor_name(composition.mission_process_namespace)}
      ] ++ shared_resource_children(opts, composition)

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp shared_resource_children(opts, composition) do
    if Keyword.get(opts, :start_shared_resources?, true) do
      contact_scheduler_global_safety_children(composition) ++
        provider_reservation_reconciler_children(composition) ++
        uplink_qualification_children(composition) ++
        pass_results_close_out_children(composition.process_namespace)
    else
      []
    end
  end

  defp contact_scheduler_global_safety_children(composition) do
    config = composition.contact_scheduler_global_safety_config

    if Keyword.get(config, :enabled, false) do
      [{Cadence.Control.Schedule.Scheduler, config}]
    else
      []
    end
  end

  defp provider_reservation_reconciler_children(composition) do
    config = composition.provider_reservation_reconciler_config

    if Keyword.get(config, :enabled, true) do
      [{Cadence.Control.Bookings.ProviderReservationReconciler, Keyword.delete(config, :enabled)}]
    else
      []
    end
  end

  # Provider-attested uplink qualification runs only when that policy is configured (#44 D2).
  defp uplink_qualification_children(
         %Composition{uplink_session_policy: Cadence.Control.UplinkQualification.Session} =
           composition
       ) do
    [
      {Cadence.Control.UplinkQualification,
       name: Cadence.Control.UplinkQualification,
       process_namespace: composition.runtime_process_namespace}
    ]
  end

  defp uplink_qualification_children(_composition), do: []

  defp pass_results_close_out_children(%{pass_results_close_out: name}) when not is_nil(name),
    do: [{Cadence.Control.PassResultsCloseOut, name: name}]

  defp pass_results_close_out_children(_namespace), do: []
end
