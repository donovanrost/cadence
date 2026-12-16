defmodule Cadence.Contacts.Supervisor do
  @moduledoc """
  Contacts' processes: the settler supervisor (DECISIONS #71: ended contacts settle here, never in
  the contact scheduler), then, unless the root starts without shared resources, the global safety
  scheduler, the provider reservation reconciler, the uplink qualification (only when that session
  policy is configured, #44 D2) and the pass-results close-out.

  The per-mission contact scheduler is not started here: it is a registered mission process
  (`Cadence.Contacts.Schedule.MissionProcess`) inside Fleet's mission control tree.
  """

  use Supervisor

  alias Cadence.Contacts.Settlement.ContactSettler
  alias Cadence.Contacts.Supervisor.Composition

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
      [{Cadence.Contacts.Schedule.Scheduler, config}]
    else
      []
    end
  end

  defp provider_reservation_reconciler_children(composition) do
    config = composition.provider_reservation_reconciler_config

    if Keyword.get(config, :enabled, true) do
      [
        {Cadence.Contacts.Bookings.ProviderReservationReconciler,
         Keyword.delete(config, :enabled)}
      ]
    else
      []
    end
  end

  # Provider-attested uplink qualification runs only when that policy is configured (#44 D2).
  defp uplink_qualification_children(
         %Composition{uplink_session_policy: Cadence.Contacts.UplinkQualification.Session} =
           composition
       ) do
    [
      {Cadence.Contacts.UplinkQualification,
       name: Cadence.Contacts.UplinkQualification,
       process_namespace: composition.runtime_process_namespace}
    ]
  end

  defp uplink_qualification_children(_composition), do: []

  defp pass_results_close_out_children(%{pass_results_close_out: name}) when not is_nil(name),
    do: [{Cadence.Contacts.PassResultsCloseOut, name: name}]

  defp pass_results_close_out_children(_namespace), do: []
end
