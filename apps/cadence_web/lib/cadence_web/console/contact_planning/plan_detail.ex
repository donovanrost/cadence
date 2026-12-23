defmodule CadenceWeb.Console.ContactPlanning.PlanDetail do
  @moduledoc """
  Plan detail for the contact-plan reads and writes that answer with it (show, S4 edit, the
  send-back), so they all carry the same keys. Contract: docs/apogee/api/scheduling.md.
  """

  alias Cadence.ContactPlanning.Planner
  alias Cadence.ContactPlanning.PlanRepairHeader
  alias Cadence.ContactPlanning.SkippedPasses

  @doc """
  The plan detail of a plan read (`ContactPlanOverview.plan_with_records`): the effective state,
  each pass's booking (K1 8e), U30 `unconfirmed` and the execution summary, and the repair
  `chain`. The plan and version the read loaded (`records`) are passed down, and the repair chain
  is loaded once for the chain fields and the repair header: the reads of the plan, its version
  and its chain do not repeat.
  """
  @spec build(Plug.Conn.t(), map(), %{
          plan: struct(),
          version: struct(),
          passes: [struct()],
          stations: map(),
          execution: map() | nil,
          runs: [struct()]
        }) ::
          map()
  def build(
        conn,
        plan,
        %{
          plan: plan_record,
          version: version,
          passes: passes,
          stations: stations,
          execution: execution,
          runs: runs
        } = records
      ) do
    now = DateTime.utc_now()

    chain =
      Planner.load_repair_chain(org_id(conn), mission_id(conn), plan.id,
        plan: plan_record,
        runs: runs,
        items: executed_items(execution)
      )

    # U30 unconfirmed, the execution summary and each pass's booking (lead), from one read.
    {bookings, confirmation} =
      conn
      |> org_id()
      |> Planner.confirmation_detail(mission_id(conn), plan.id,
        records: records,
        execution: execution
      )
      |> Map.pop(:bookings)

    plan
    |> Map.put(:state, execution_state(conn, plan, execution))
    |> with_bookings(bookings)
    |> Map.merge(confirmation)
    |> Map.merge(chain_fields(chain))
    |> Map.put(
      :repair,
      PlanRepairHeader.for_plan(org_id(conn), mission_id(conn), plan.id, now, chain: chain)
    )
    |> Map.put(:approval_setting, approval_setting(conn))
    # #273: the passes an approval would leave out (booking window closed), with the digest the
    # approver sends back and when the set next changes. One call to the domain's rule.
    |> Map.merge(
      SkippedPasses.for_read(plan_record, version, now, stations: stations, passes: passes)
    )
  end

  # The execution items the read has, as the repair chain takes them: by plan, for the approved
  # version they were read at.
  defp executed_items(%{approved: approved, items: items}),
    do: %{approved.contact_plan_id => {approved.contact_plan_version, items}}

  defp executed_items(_not_approved), do: %{}

  @doc "A page of passes (`ContactPlanOverview.passes_page/5`) with each pass's booking."
  @spec with_bookings(Plug.Conn.t(), binary(), map()) :: map()
  def with_bookings(conn, plan_id, page) do
    %{bookings: bookings} =
      Planner.confirmation_detail(org_id(conn), mission_id(conn), plan_id)

    with_bookings(page, bookings)
  end

  @doc """
  #257: the mission's approval setting at read time, `"direct"` or `"independent"`, on the plan
  detail and the plans list rows, so the console offers the right act.
  """
  @spec approval_setting(Plug.Conn.t()) :: binary()
  def approval_setting(conn), do: Planner.approval_setting(org_id(conn), mission_id(conn))

  # K1 8e: passes[].booking, null for a pass the approved version doesn't book (or before approval).
  defp with_bookings(%{passes: passes} = plan, bookings) when is_list(passes),
    do: %{plan | passes: Enum.map(passes, &Map.put(&1, :booking, bookings[&1.snapshot_id]))}

  defp with_bookings(plan, _bookings), do: plan

  # qa #30: the day's repair chain (root first, then applied repairs) and its head.
  defp chain_fields({:ok, chain}),
    do: %{
      chain: Enum.map(chain.plans, &%{id: &1, version: chain.versions[&1]}),
      chain_head: chain.head
    }

  defp chain_fields({:error, _not_found}), do: %{chain: [], chain_head: nil}

  @doc "A plan read with its derived state (`interrupted`, `unconfirmed`, …)."
  @spec effective_state(Plug.Conn.t(), map()) :: map()
  def effective_state(conn, plan),
    do: %{
      plan
      | state: Planner.plan_state(org_id(conn), mission_id(conn), plan.id, plan.state)
    }

  # The state from the execution items the read already has: nothing more is read for it.
  defp execution_state(conn, plan, execution) do
    items = if execution, do: execution.items, else: []
    Planner.plan_state(org_id(conn), mission_id(conn), plan.id, plan.state, items: items)
  end

  defp org_id(conn), do: conn.assigns.current_scope.organization_id
  defp mission_id(conn), do: conn.assigns.current_mission.mission_id
end
