defmodule CadenceWeb.Console.Workspace.MissionChannel do
  @moduledoc """
  `mission:<mission_id>` — live change notifications for one mission.

  The channel pushes coalesced `invalidate` events naming the resources that
  changed (`commanding`, `telemetry`, `limits`, ...); the SPA refetches the
  affected REST reads. This mirrors the existing dashboard runtime, which reads
  through invalidated caches instead of streaming per-packet updates.

  Contract: `docs/apogee/api/realtime.md`.
  """

  use Phoenix.Channel

  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation
  alias CadenceWeb.Console.{Access, ChannelAccess}
  alias CadenceWeb.Console.ContactPlanning.SchedulingRunner
  alias CadenceWeb.Console.Contacts.ContactChanges
  alias CadenceWeb.Console.Fleet.{ConfigJSON, ConfigLive}
  alias CadenceWeb.Console.Fleet.FleetPush
  alias CadenceWeb.Console.Telemetry.LimitTransitions
  alias CadenceWeb.Console.Workspace.InvalidationHints
  alias CadenceWeb.Observability.RequestCost

  @flush_ms 500

  @read_update_resources %{
    commanding_changed: "commanding",
    alarms_changed: "alarms",
    contacts_changed: "contacts",
    contact_plans_changed: "contact_plans",
    stations_changed: "stations",
    predicted_passes_changed: "predicted_passes",
    providers_changed: "providers",
    pass_results_changed: "pass_results",
    attention_changed: "attention",
    protocol_anomalies_changed: "protocol_anomalies",
    spacecraft_configuration_changed: "spacecraft",
    dashboards_changed: "dashboards",
    settings_changed: "settings",
    configuration_changed: "configuration",
    activations_changed: "activations",
    # R93: a data-source run (a provisioning or backend lifecycle job) changed state.
    data_source_runs_changed: "data_source_runs",
    # R113: a requirement, template or the active fleet planning policy changed (Readiness).
    planning_setup_changed: "planning_setup"
  }

  @doc false
  # The read-update events and the `invalidate` resource each becomes (tests).
  def read_update_resources, do: @read_update_resources

  @runtime_resources %{
    catalog_revision_changed: "catalog",
    limit_definition_changed: "limits",
    data_source_binding_changed: "data_sources",
    source_health_changed: "data_sources",
    source_watermark_changed: "telemetry",
    historical_data_changed: "telemetry",
    telemetry_revision_state_changed: "telemetry",
    events_changed: "events",
    dashboard_version_changed: "dashboards"
  }

  @doc "Resource names the channel can emit in `invalidate` payloads."
  @spec resources() :: [binary()]
  def resources do
    (["alarms"] ++ Map.values(@read_update_resources) ++ Map.values(@runtime_resources))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @impl true
  def join("mission:" <> mission_id, _payload, socket),
    do:
      RequestCost.channel(:join, "mission", __MODULE__, fn -> join_mission(mission_id, socket) end)

  defp join_mission(mission_id, socket) do
    case Access.authorize_mission(socket.assigns.console_credentials, mission_id) do
      {:ok, scope, mission} ->
        :ok = subscribe(scope.organization_id, mission.mission_id)

        {:ok, %{mission_id: mission.mission_id, resources: resources()},
         socket
         |> assign(
           scope: scope,
           organization_id: scope.organization_id,
           mission_id: mission.mission_id,
           pending: InvalidationHints.new(),
           flush_timer: nil
         )
         |> ConfigLive.join()
         |> FleetPush.join()
         |> ChannelAccess.watch()}

      {:error, reason} ->
        {:error, %{reason: Atom.to_string(reason)}}
    end
  end

  @impl true
  # The person's access changed (#1153): re-check, and close if it no longer passes.
  def handle_info({:access_changed, _user_id} = message, socket),
    do: ChannelAccess.handle_changed(socket, message)

  def handle_info(:admin_mode_expired, socket),
    do: ChannelAccess.handle_changed(socket, :admin_mode_expired)

  # A scoped event says which group it is about (`ScopedReadUpdates`).
  def handle_info({:commanding_changed, organization_id, mission_id, scope}, socket) do
    if {organization_id, mission_id} ==
         {socket.assigns.organization_id, socket.assigns.mission_id},
       do: {:noreply, mark(socket, "commanding", hint(scope))},
       else: {:noreply, socket}
  end

  def handle_info({event, organization_id, mission_id}, socket)
      when is_map_key(@read_update_resources, event) do
    if {organization_id, mission_id} ==
         {socket.assigns.organization_id, socket.assigns.mission_id} do
      socket = mark(socket, Map.fetch!(@read_update_resources, event))

      # Pass rows carry their attention item (U32), so an attention change is a contacts change; and
      # a booking that settles (canceled, pass ended) can close a pass_release item without an
      # attention event of its own (domain 548b8dd9).
      socket =
        case event do
          :attention_changed -> mark(socket, "contacts")
          :contacts_changed -> mark(socket, "attention")
          _other -> socket
        end

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:scheduling_progress, progress}, socket) do
    push(socket, "scheduling_progress", ConfigJSON.encode(progress))
    {:noreply, socket |> mark("contacts") |> mark("contact_plans")}
  end

  def handle_info({:change_set_progress, set_id, step}, socket) do
    push(socket, "change_set_progress", ConfigLive.progress_payload(set_id, step))
    {:noreply, socket}
  end

  def handle_info({:config_runtime, runtime}, socket) do
    push(socket, "config_runtime", ConfigLive.runtime_payload(runtime))
    {:noreply, socket}
  end

  def handle_info({:console_contacts_changed, mission_id}, socket) do
    if mission_id == socket.assigns.mission_id,
      do: {:noreply, mark(socket, "contacts")},
      else: {:noreply, socket}
  end

  def handle_info({:console_limit_transition, mission_id, _spacecraft_id}, socket) do
    if mission_id == socket.assigns.mission_id,
      do: {:noreply, mark(socket, "alarms")},
      else: {:noreply, socket}
  end

  def handle_info({:dashboard_runtime_invalidated, %{boundary: boundary} = event}, socket) do
    resource = Map.get(@runtime_resources, boundary, to_string(boundary))
    {:noreply, mark(socket, resource, hint(event))}
  end

  # The fleet push: its queued subscription, the mission source's loads, and the source going down.
  def handle_info(:fleet_snapshot = message, socket),
    do: {:noreply, FleetPush.handle(message, socket)}

  def handle_info({:fleet_delta, _delta} = message, socket),
    do: {:noreply, FleetPush.handle(message, socket)}

  def handle_info({:DOWN, _ref, :process, _pid, _reason} = message, socket),
    do: {:noreply, FleetPush.handle(message, socket)}

  def handle_info(:flush, socket) do
    pending = socket.assigns.pending

    if not InvalidationHints.empty?(pending),
      do: push(socket, "invalidate", InvalidationHints.payload(pending))

    {:noreply, assign(socket, pending: InvalidationHints.new(), flush_timer: nil)}
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  # Opt-in fleet push (api-ops). Contract: realtime.md, "fleet".
  @impl true
  def handle_in("fleet:subscribe", _payload, socket),
    do: {:reply, :ok, FleetPush.subscribe(socket)}

  def handle_in("fleet:unsubscribe", _payload, socket),
    do: {:reply, :ok, FleetPush.unsubscribe(socket)}

  # What a hint is about: a group, the spacecraft a telemetry write named, or everything.
  defp hint({:group, id}), do: {:ids, [id]}
  defp hint({:groups, ids}), do: {:ids, ids}
  defp hint(%{scope: %{spacecraft_ids: [_ | _] = ids}}), do: {:ids, ids}
  defp hint(_unscoped), do: :all

  defp mark(socket, resource, scope \\ :all) do
    socket =
      socket
      |> assign(:pending, InvalidationHints.add(socket.assigns.pending, resource, scope))
      |> FleetPush.note(resource)

    case socket.assigns.flush_timer do
      nil -> assign(socket, :flush_timer, Process.send_after(self(), :flush, @flush_ms))
      _scheduled -> socket
    end
  end

  defp subscribe(organization_id, mission_id) do
    Enum.each(Map.keys(@read_update_resources), fn event ->
      :ok = ScopedReadUpdates.subscribe(event, organization_id, mission_id)
    end)

    :ok = LimitTransitions.subscribe(mission_id)
    :ok = SchedulingRunner.subscribe(mission_id)
    :ok = ContactChanges.subscribe(mission_id)
    RuntimeInvalidation.subscribe(%{organization_id: organization_id, mission_id: mission_id})
  end
end
