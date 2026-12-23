defmodule Cadence.ContactPlanning.Planner.ContactPlanExecutions do
  @moduledoc "Restart-safe execution of approved Contact Plan selections."

  import Ecto.Query

  alias Cadence.ContactPlanning.PlanningPolicies
  alias Cadence.ContactPlanning.Plans, as: PlanRecords
  alias Cadence.ContactPlanning.PlanUpdates
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy

  alias Cadence.ContactPlanning.Planner.{ContactPlanExecutionItem, Planner}

  alias Cadence.ContactPlanning.Planner.FleetRunLock
  alias Cadence.ContactPlanning.Plans.Contracts.ExpiredPasses

  alias Cadence.ContactPlanning.Plans.Contracts.ContentHash

  alias Cadence.ContactPlanning.ApprovedPlans.Contracts.ApprovedContactPlan

  alias Cadence.Contacts.Bookings
  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.GroundNetwork.ProviderScheduling

  alias Cadence.ContactPlanning.Planner.Store.ContactPlanExecutionItemRow

  alias Cadence.Platform.Repo

  @processable_states ~w(pending requesting)

  @doc false
  @spec accept(ApprovedContactPlan.t()) :: :ok | {:error, term()}
  def accept(%ApprovedContactPlan{} = approved_plan) do
    results =
      Enum.map(approved_plan.opportunity_snapshot_ids, fn snapshot_id ->
        idempotency_key =
          "cadence:contact-plan:" <>
            ContentHash.sha256(%{
              "plan_id" => approved_plan.contact_plan_id,
              "plan_version" => approved_plan.contact_plan_version,
              "snapshot_id" => snapshot_id
            })

        ContactPlanExecutionItem.new(%{
          organization_id: approved_plan.organization_id,
          mission_id: approved_plan.mission_id,
          contact_plan_id: approved_plan.contact_plan_id,
          contact_plan_version: approved_plan.contact_plan_version,
          contact_opportunity_snapshot_id: snapshot_id,
          idempotency_key: idempotency_key,
          lifecycle_state: :pending,
          attempt_count: 0,
          last_error_document: %{}
        })
        |> ContactPlanExecutionItemRow.changeset()
        |> Repo.insert(on_conflict: :nothing)
      end)

    case Enum.find(results, &match?({:error, _}, &1)) do
      nil -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @spec execute(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, %{plan: struct(), items: [ContactPlanExecutionItem.t()]}} | {:error, term()}
  def execute(%Scope{} = current_scope, mission_id, plan_id, opts \\ [])
      when is_binary(mission_id) and is_binary(plan_id) and is_list(opts) do
    # Every path (console, automation, legacy) runs under the plan's execution lock, so two
    # runs never claim the same items (api 2026-11-13). Re-entrant for a caller holding it.
    FleetRunLock.with_key(execution_key(current_scope.organization_id, mission_id, plan_id), fn ->
      execute_locked(current_scope, mission_id, plan_id, opts)
    end)
  end

  @doc "The advisory lock key a plan's execution holds (`ContactPlanning.execute_plan/5` reads it too)."
  @spec execution_key(binary(), binary(), binary()) :: [binary()]
  def execution_key(organization_id, mission_id, plan_id),
    do: ["cadence.contact_plan.execute", organization_id, mission_id, plan_id]

  defp execute_locked(current_scope, mission_id, plan_id, opts) do
    with :ok <- authorize_execution(current_scope, mission_id, opts),
         {:ok, plan} <- begin_execution(current_scope, mission_id, plan_id, opts),
         items <-
           list(
             current_scope.organization_id,
             mission_id,
             plan.contact_plan_id,
             plan.approved_version
           ),
         booking_opts =
           Keyword.put(
             opts,
             :station_index,
             GroundStations.station_ref_index(current_scope.organization_id, mission_id)
           ),
         _processed <- process_items(items, booking_opts),
         # A booking confirmed while its item was being written settles here; one confirmed
         # later settles through BookingOutcomeListener.booking_settled/1.
         _settled <-
           settle_uncertain(current_scope.organization_id, mission_id, plan, booking_opts),
         {:ok, projected_plan, projected_items} <-
           project_plan(
             current_scope.organization_id,
             mission_id,
             plan.contact_plan_id,
             plan.approved_version,
             opts
           ) do
      {:ok, %{plan: projected_plan, items: projected_items}}
    end
  end

  @spec list(binary(), binary(), binary(), pos_integer()) :: [ContactPlanExecutionItem.t()]
  def list(organization_id, mission_id, plan_id, plan_version) do
    organization_id
    |> execution_items(mission_id, plan_id, plan_version)
    |> Repo.all()
    |> Enum.map(&ContactPlanExecutionItemRow.to_domain/1)
  end

  @doc """
  The execution items of several plan versions in one read, `[{plan_id, version}]`: the items of
  each as `list/4` gives them, grouped by plan (`%{plan_id => [item]}`).
  """
  @spec list_for(binary(), binary(), [{binary(), pos_integer()}]) :: %{
          binary() => [ContactPlanExecutionItem.t()]
        }
  def list_for(_organization_id, _mission_id, []), do: %{}

  def list_for(organization_id, mission_id, versions) do
    {plan_ids, numbers} = Enum.unzip(versions)

    ContactPlanExecutionItemRow
    |> where(
      [item],
      item.organization_id == ^organization_id and item.mission_id == ^mission_id and
        fragment(
          "(?, ?) IN (SELECT * FROM unnest(?::text[], ?::integer[]))",
          item.contact_plan_id,
          item.contact_plan_version,
          ^plan_ids,
          ^numbers
        )
    )
    |> order_by([item], asc: item.inserted_at, asc: item.contact_plan_execution_item_id)
    |> Repo.all()
    |> Enum.map(&ContactPlanExecutionItemRow.to_domain/1)
    |> Enum.group_by(& &1.contact_plan_id)
  end

  @doc "Booking rows and their SQL counts from the same snapshot of the plan version."
  def list_with_counts(org, mission, plan_id, version) do
    rows =
      org
      |> execution_items(mission, plan_id, version)
      |> select(
        [i],
        {i,
         %{
           requested: over(filter(count(), i.lifecycle_state != "skipped"), []),
           skipped: over(filter(count(), i.lifecycle_state == "skipped"), []),
           confirmed: over(filter(count(), i.lifecycle_state == "reserved"), []),
           uncertain: over(filter(count(), i.lifecycle_state == "uncertain"), []),
           rejected: over(filter(count(), i.lifecycle_state == "rejected"), []),
           failed:
             over(
               filter(
                 count(),
                 i.lifecycle_state == "failed" and
                   not is_nil(i.provider_reservation_id) and i.provider_reservation_id != ""
               ),
               []
             )
         }}
      )
      |> Repo.all()

    case rows do
      [] ->
        {[], nil}

      [{_, counts} | _] ->
        {Enum.map(rows, fn {row, _} -> ContactPlanExecutionItemRow.to_domain(row) end), counts}
    end
  end

  defp execution_items(organization_id, mission_id, plan_id, plan_version) do
    ContactPlanExecutionItemRow
    |> where(
      [item],
      item.organization_id == ^organization_id and item.mission_id == ^mission_id and
        item.contact_plan_id == ^plan_id and item.contact_plan_version == ^plan_version
    )
    |> order_by([item], asc: item.inserted_at, asc: item.contact_plan_execution_item_id)
  end

  @doc "One execution item, scoped to its mission."
  @spec fetch_item(binary(), binary(), binary()) ::
          {:ok, ContactPlanExecutionItem.t()} | {:error, :contact_plan_execution_item_not_found}
  def fetch_item(organization_id, mission_id, item_id) do
    case Repo.get_by(ContactPlanExecutionItemRow,
           organization_id: organization_id,
           mission_id: mission_id,
           contact_plan_execution_item_id: item_id
         ) do
      nil -> {:error, :contact_plan_execution_item_not_found}
      row -> {:ok, ContactPlanExecutionItemRow.to_domain(row)}
    end
  end

  @doc "Keeps execution claims stable through a short reviewed repair transaction."
  def list_locked(org, mission, plan_id, version) do
    if Repo.in_transaction?() do
      items =
        ContactPlanExecutionItemRow
        |> where(
          [i],
          i.organization_id == ^org and i.mission_id == ^mission and i.contact_plan_id == ^plan_id and
            i.contact_plan_version == ^version
        )
        |> order_by([i], asc: i.contact_plan_execution_item_id)
        |> lock("FOR SHARE")
        |> Repo.all()
        |> Enum.map(&ContactPlanExecutionItemRow.to_domain/1)

      {:ok, items}
    else
      {:error, :contact_plan_execution_transaction_required}
    end
  end

  # #268: the executing scope is recorded as the one who started booking (not the approver); the
  # projection writes it only on the approved -> executing claim.
  defp begin_execution(%Scope{} = scope, mission_id, plan_id, opts) do
    %{"id" => started_by} = Scope.audit_actor(scope)

    PlanRecords.start_execution_projection(
      scope.organization_id,
      mission_id,
      plan_id,
      now(opts),
      started_by
    )
  end

  defp process_item(
         %{provider_reservation_id: reservation_id, lifecycle_state: state} = item,
         opts
       )
       when is_binary(reservation_id) and reservation_id != "" and
              state in [:pending, :requesting, :uncertain] do
    case Bookings.fetch_provider_reservation(
           item.organization_id,
           item.mission_id,
           reservation_id
         ) do
      {:ok, reservation} -> finish_with_reservation(item, reservation, opts)
      {:error, reason} -> finish_without_reservation(item, :failed, reason, opts)
    end
  end

  defp process_item(item, opts) do
    processable =
      @processable_states ++ if(Keyword.get(opts, :retry_failed, false), do: ["failed"], else: [])

    if Atom.to_string(item.lifecycle_state) in processable do
      with {:ok, claimed} <- claim_item(item, opts),
           {:ok, snapshot} <- fetch_snapshot(claimed) do
        process_snapshot(claimed, snapshot, opts)
      else
        # Someone else moved the item on since it was read: theirs to finish, never ours to fail.
        {:error, :contact_plan_execution_item_not_processable} -> fetch_item_state(item)
        {:error, reason} -> finish_without_reservation(item, :failed, reason, opts)
      end
    else
      {:ok, item}
    end
  end

  defp process_snapshot(item, snapshot, opts) do
    if ExpiredPasses.closed?(snapshot, now(opts)) do
      finish_closed_window(item, snapshot, opts)
    else
      case resolve_exact_route(snapshot, opts) do
        {:ok, route} -> reserve(item, snapshot, route, opts)
        {:error, reason} -> finish_without_reservation(item, :failed, reason, opts)
      end
    end
  end

  # A previous execution may have written a durable attempt before linking it to the item.
  defp finish_closed_window(item, snapshot, opts) do
    with provider_id when is_binary(provider_id) <- snapshot.route_binding_document["provider_id"],
         {:ok, reservation} <-
           Bookings.fetch_provider_reservation_by_idempotency_key(
             item.organization_id,
             item.mission_id,
             provider_id,
             item.idempotency_key
           ) do
      finish_with_reservation(item, reservation, opts)
    else
      _missing ->
        finish_without_reservation(item, :skipped, :opportunity_expired, opts)
    end
  end

  defp fetch_item_state(item),
    do: fetch_item(item.organization_id, item.mission_id, item.contact_plan_execution_item_id)

  defp process_items(items, opts) do
    items
    |> Task.async_stream(
      &process_item(&1, opts),
      ordered: true,
      max_concurrency: Keyword.get(opts, :execution_concurrency, 1),
      timeout: :infinity
    )
    |> Enum.to_list()
  end

  defp claim_item(item, opts) do
    now = now(opts)

    Repo.transaction(fn ->
      row =
        ContactPlanExecutionItemRow
        |> where(
          [candidate],
          candidate.contact_plan_execution_item_id == ^item.contact_plan_execution_item_id
        )
        |> lock("FOR UPDATE")
        |> Repo.one!()

      processable =
        @processable_states ++
          if(Keyword.get(opts, :retry_failed, false), do: ["failed"], else: [])

      if row.lifecycle_state in processable do
        row
        |> ContactPlanExecutionItemRow.transition_changeset(%{
          lifecycle_state: "requesting",
          provider_reservation_id: row.provider_reservation_id,
          attempt_count: row.attempt_count + 1,
          last_error_document: %{},
          started_at: row.started_at || now,
          completed_at: nil
        })
        |> Repo.update!()
        |> ContactPlanExecutionItemRow.to_domain()
      else
        Repo.rollback(:contact_plan_execution_item_not_processable)
      end
    end)
    |> normalize_transaction()
  end

  defp fetch_snapshot(item) do
    case PlanRecords.fetch_opportunity_snapshot(
           item.organization_id,
           item.mission_id,
           item.contact_opportunity_snapshot_id
         ) do
      {:error, :contact_opportunity_snapshot_not_found} ->
        {:error, :contact_plan_execution_snapshot_not_found}

      result ->
        result
    end
  end

  defp resolve_exact_route(snapshot, opts) do
    resolver =
      Keyword.get(opts, :resolve_route, &ProviderScheduling.resolve_ready_downlink_route/4)

    binding = snapshot.route_binding_document

    case resolver.(
           snapshot.organization_id,
           snapshot.mission_id,
           binding["spacecraft_id"],
           binding["route_key"]
         ) do
      {:ok, route} ->
        if Planner.route_binding(route) == binding,
          do: {:ok, route},
          else: {:error, :contact_plan_execution_route_changed}

      {:error, _reason} ->
        {:error, :contact_plan_execution_route_not_ready}

      _other ->
        {:error, :contact_plan_execution_route_resolution_malformed}
    end
  end

  defp reserve(item, snapshot, route, opts) do
    reserve_fun = Keyword.get(opts, :reserve, &Bookings.reserve_provider_booking/5)
    attrs = booking_attrs(item, snapshot, route, Keyword.fetch!(opts, :station_index))

    result =
      reserve_fun.(
        item.organization_id,
        item.mission_id,
        route.provider_id,
        attrs,
        Keyword.get(opts, :provider_opts, [])
      )

    case result do
      {:ok, %{provider_reservation: %ProviderReservation{} = reservation}} ->
        finish_with_reservation(item, reservation, opts)

      {:error, {:provider_reservation_not_confirmed, %ProviderReservation{} = reservation}} ->
        finish_with_reservation(item, reservation, opts)

      # The provider was called and refused on configuration: the item is placed (it has its
      # reservation) and keeps the category, instead of a generic never-sent failure (api).
      {:error, {:provider_configuration_failure, %ProviderReservation{} = reservation, reason}} ->
        finish_item(
          item,
          :failed,
          reservation.provider_reservation_id,
          Map.put(safe_error(:provider_configuration_failure), "reason", safe_reason(reason)),
          opts
        )

      {:error, reason} ->
        finish_without_reservation(item, :failed, reason, opts)

      _other ->
        finish_without_reservation(item, :failed, :malformed_provider_booking_result, opts)
    end
  end

  defp booking_attrs(item, snapshot, route, stations) do
    opportunity = snapshot.normalized_opportunity_document

    %{
      "provider_version" => route.provider_version,
      "opportunity_ref" => snapshot.provider_opportunity_ref,
      "provider_spacecraft_ref" => route.provider_spacecraft_ref,
      "spacecraft_id" => route.spacecraft_id,
      "transport_id" => route.transport_id,
      "transport_version" => route.transport_version,
      "service_profile_ref" => route.service_profile_ref,
      "delivery_profile_ref" => route.delivery_profile_ref,
      "provider_profile_id" => route.provider_profile_id,
      "provider_profile_version" => route.provider_profile_version,
      "source_endpoint_refs" => [route.source_endpoint_id],
      "path_template_ids" => [route.path_template_id],
      "path_template_version" => route.path_template_version,
      "routing_rule_id" => route.routing_rule_id,
      "starts_at" => snapshot.starts_at,
      "ends_at" => snapshot.ends_at,
      "ground_station_ref" => opportunity["ground_station_ref"],
      "antenna_or_service_pool_ref" => opportunity["antenna_or_service_pool_ref"],
      "transport_display_name" =>
        Map.get(route, :transport_display_name, route.route_display_name),
      "service_display_name" => route.service_display_name,
      "delivery_display_name" => route.delivery_display_name,
      "delivery_operator_summary" =>
        Map.get(route, :delivery_operator_summary, route.delivery_display_name),
      "idempotency_key" => item.idempotency_key,
      "contact_requirement_id" => snapshot.contact_requirement_id,
      "contact_requirement_version" => snapshot.contact_requirement_version,
      "contact_plan_id" => item.contact_plan_id,
      "contact_plan_version" => item.contact_plan_version,
      "contact_opportunity_snapshot_id" => item.contact_opportunity_snapshot_id,
      "uplink" =>
        Bookings.uplink_leg_for_booking(
          item.organization_id,
          item.mission_id,
          route.spacecraft_id,
          opportunity["ground_station_ref"],
          route.provider_id,
          stations
        )
    }
  end

  defp settle_uncertain(organization_id, mission_id, plan, opts) do
    organization_id
    |> list(mission_id, plan.contact_plan_id, plan.approved_version)
    |> Enum.filter(&(&1.lifecycle_state == :uncertain))
    |> Enum.each(&process_item(&1, opts))
  end

  @doc false
  def finish_with_reservation(item, reservation, opts) do
    case exact_reservation_binding(item, reservation) do
      :ok ->
        {state, error} = execution_outcome(reservation)
        finish_item(item, state, reservation.provider_reservation_id, error, opts)

      {:error, reason} ->
        finish_without_reservation(item, :failed, reason, opts)
    end
  end

  defp exact_reservation_binding(item, reservation) do
    if reservation.contact_plan_id == item.contact_plan_id and
         reservation.contact_plan_version == item.contact_plan_version and
         reservation.contact_opportunity_snapshot_id == item.contact_opportunity_snapshot_id and
         reservation.idempotency_key == item.idempotency_key,
       do: :ok,
       else: {:error, :contact_plan_execution_reservation_binding_mismatch}
  end

  defp execution_outcome(%ProviderReservation{lifecycle_state: state})
       when state in [:confirmed, :active, :completed],
       do: {:reserved, %{}}

  defp execution_outcome(%ProviderReservation{lifecycle_state: :rejected} = reservation),
    do: {:rejected, reservation.last_error_document}

  defp execution_outcome(%ProviderReservation{lifecycle_state: :failed} = reservation),
    do: {:failed, reservation.last_error_document}

  defp execution_outcome(%ProviderReservation{} = reservation),
    do: {:uncertain, reservation.last_error_document}

  defp finish_without_reservation(item, state, reason, opts) do
    finish_item(item, state, item.provider_reservation_id, safe_error(reason), opts)
  end

  @doc false
  def finish_item(item, state, provider_reservation_id, error, opts) do
    now = now(opts)

    case Repo.get(ContactPlanExecutionItemRow, item.contact_plan_execution_item_id) do
      nil ->
        {:error, :contact_plan_execution_item_not_found}

      row ->
        row
        |> ContactPlanExecutionItemRow.transition_changeset(%{
          lifecycle_state: Atom.to_string(state),
          provider_reservation_id: provider_reservation_id,
          attempt_count: row.attempt_count,
          last_error_document: error,
          started_at: row.started_at || now,
          completed_at: if(state in [:reserved, :rejected, :failed, :skipped], do: now, else: nil)
        })
        |> Repo.update()
        |> case do
          {:ok, updated} ->
            {:ok, announce_uncertain(row, ContactPlanExecutionItemRow.to_domain(updated))}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  # S10: a plan can turn unconfirmed by time alone; tell the console when it does.
  defp announce_uncertain(%{lifecycle_state: before}, %{lifecycle_state: :uncertain} = item)
       when before != "uncertain" and not is_nil(item.started_at) do
    PlanUpdates.when_unconfirmed(item.organization_id, item.mission_id, item.started_at)
    item
  end

  defp announce_uncertain(_row, item), do: item

  @doc false
  # #279 (folded into #273): the plan row is locked BEFORE its items are read, in the same
  # transaction as the write. Two projections of one plan (execute's last one and a late
  # booking_settled's) then run one after the other, and the later one reads every item the
  # earlier committed, so an older read can never land last and leave a fully booked plan reading
  # 'partially_reserved'.
  def project_plan(organization_id, mission_id, plan_id, plan_version, opts) do
    Repo.transaction(fn ->
      with {:ok, _plan, _version} <-
             PlanRecords.fetch_plan_locked(organization_id, mission_id, plan_id),
           items = list(organization_id, mission_id, plan_id, plan_version),
           {:ok, plan} <-
             PlanRecords.update_execution_projection(
               organization_id,
               mission_id,
               plan_id,
               plan_version,
               projection_state(items),
               projection_reason(items),
               now(opts)
             ) do
        {plan, items}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, {plan, items}} -> {:ok, plan, items}
      {:error, reason} -> {:error, reason}
    end
  end

  defp projection_state([]), do: :executing

  defp projection_state(items) do
    states = for item <- items, item.lifecycle_state != :skipped, do: item.lifecycle_state
    reserved_count = Enum.count(states, &(&1 == :reserved))

    cond do
      states == [] -> :windows_closed
      reserved_count == length(states) -> :reserved
      reserved_count > 0 -> :partially_reserved
      Enum.all?(states, &(&1 in [:rejected, :failed])) -> :failed
      true -> :executing
    end
  end

  defp projection_reason(items) do
    counts = items |> Enum.frequencies_by(& &1.lifecycle_state)

    counts
    |> Enum.sort_by(fn {state, _count} -> state end)
    |> Enum.map_join(", ", fn {state, count} -> "#{state}=#{count}" end)
    |> then(&"execution projection: #{&1}")
  end

  defp authorize_member(current_scope, mission_id) do
    Policy.authorize(current_scope, :operate_mission, %{
      organization_id: current_scope.organization_id,
      mission_id: mission_id
    })
  end

  defp authorize_execution(%Scope{actor_kind: :user} = scope, mission_id, _opts),
    do: authorize_member(scope, mission_id)

  defp authorize_execution(%Scope{actor_kind: :service} = scope, mission_id, opts) do
    grant_id = Keyword.get(opts, :automation_grant_id)
    evidence = Keyword.get(opts, :automation_evidence, %{})

    case PlanningPolicies.authorize_automation(
           scope,
           mission_id,
           grant_id,
           :execute,
           evidence,
           opts
         ) do
      {:ok, _grant} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp safe_error(reason) when is_atom(reason), do: %{"code" => Atom.to_string(reason)}
  defp safe_error({reason, _detail}) when is_atom(reason), do: %{"code" => Atom.to_string(reason)}

  defp safe_error({reason, _first, _second}) when is_atom(reason),
    do: %{"code" => Atom.to_string(reason)}

  defp safe_error(_reason), do: %{"code" => "provider_booking_failed"}

  # A provider reason's category and detail only (no evidence blobs or terms).
  defp safe_reason(%{} = reason) do
    reason = Map.get(reason, "reason", Map.get(reason, :reason, reason))

    if is_map(reason),
      do: %{
        "category" => text(reason["category"] || reason[:category]),
        "detail" => text(reason["detail"] || reason[:detail])
      },
      else: %{"category" => nil, "detail" => nil}
  end

  defp safe_reason(reason) when is_atom(reason),
    do: %{"category" => Atom.to_string(reason), "detail" => nil}

  defp safe_reason(_reason), do: %{"category" => nil, "detail" => nil}

  defp text(value) when is_binary(value), do: String.slice(value, 0, 500)
  defp text(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp text(_value), do: nil

  defp normalize_transaction({:ok, result}), do: {:ok, result}
  defp normalize_transaction({:error, reason}), do: {:error, reason}

  defp now(opts),
    do: opts |> Keyword.get(:now, DateTime.utc_now()) |> DateTime.truncate(:microsecond)
end
