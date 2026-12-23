defmodule Cadence.ContactPlanning.Planner do
  @moduledoc """
  The control half of contact planning: what runs a plan once operators have authored the intent
  (`Cadence.ContactPlanning.Plans`), and the console's scheduling use cases over both.

  It owns the planner and the fleet planner and search that turn a requirement and a policy into
  planning runs, the fleet automation that acts on a run under an automation grant, repairs and
  their chains, the approval of a plan together with the acceptance of its execution items, the
  execution of an approved plan into execution items, the confirmation window of its bookings,
  and the booking outcomes that settle them.

  This module is the surface other layers call. The scheduling use cases (a draft run, editing,
  submitting, approving and executing a plan, and a plan's state) compose the reviewed flows
  instead of re-implementing them:

  - `start_draft/4`: fleet-run preview + create for a UTC day (the evidence
    pattern), recording the client's `operation_id` on the run in the same
    transaction, so a replay on any node finds it.
  - `run_draft/3` and `continue_draft/3`: execute or resume the run. These block
    on provider searches, so callers run them off the request path.
  - `draft_state/3`: the run's lifecycle, plus `interrupted` when a run sits
    queued/running with no session holding its execution lock.

  Authorization is the domain's own (`operate_mission`). Everything else in the feature is
  internal.
  """

  alias Cadence.ContactPlanning.ApprovedPlans
  alias Cadence.ContactPlanning.ApprovedPlans.Contracts.ApprovedContactPlan
  alias Cadence.ContactPlanning.Planner.PlanApproval
  alias Cadence.ContactPlanning.Planner.PlanConfirmation
  alias Cadence.ContactPlanning.Planner.PlanResubmission
  alias Cadence.ContactPlanning.Planner.PlanSubmissions
  alias Cadence.ContactPlanning.Planner.UnconfirmedBookings
  alias Cadence.ContactPlanning.Plans, as: PlanRecords
  alias Cadence.ContactPlanning.StationConflicts
  alias Cadence.Contacts.Bookings
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy

  alias Cadence.ContactPlanning.Planner.{
    ContactPlanExecutionItem,
    ContactPlanExecutions,
    FleetPlanner,
    FleetRepairs,
    FleetRunActions,
    FleetRunRepairs,
    RepairChain
  }

  alias Cadence.ContactPlanning.Planner.{
    FleetPlanningRuns,
    FleetPlanningStarts,
    FleetRunLock,
    FleetRunReviews
  }

  alias Cadence.ContactPlanning.Plans.Contracts.{ContactPlan, FleetPlanningRun}

  # A queued run gets this long for its task to take the execution lock.
  @queued_grace_s 60

  @spec start_draft(Scope.t(), binary(), Date.t(), binary()) ::
          {:ok, FleetPlanningRun.t(), :created | :replayed} | {:error, term()}
  def start_draft(%Scope{} = scope, mission_id, %Date{} = day, operation_id)
      when is_binary(operation_id) do
    case FleetPlanningRuns.fetch_by_operation(scope.organization_id, mission_id, operation_id) do
      {:ok, run} ->
        {:ok, run, :replayed}

      {:error, :fleet_planning_run_not_found} ->
        create_draft(scope, mission_id, day, operation_id)
    end
  end

  @doc """
  The template fan-out a draft of `day` (one UTC day, as start_draft/4 drafts it) counts toward
  the 50,000 limit, with the templates its per-run cap cuts short (U52, the Start screen's
  estimate): `{:ok, %{count, limit, capped: [%{template_id, limit, last_at}]}}`.
  """
  @spec draft_template_estimate(Scope.t(), binary(), Date.t()) :: {:ok, map()} | {:error, term()}
  def draft_template_estimate(%Scope{} = scope, mission_id, %Date{} = day) do
    FleetPlanningStarts.estimate(scope, mission_id, %{
      horizon_start: DateTime.new!(day, ~T[00:00:00], "Etc/UTC"),
      horizon_end: day |> Date.add(1) |> DateTime.new!(~T[00:00:00], "Etc/UTC")
    })
  end

  @spec run_draft(Scope.t(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def run_draft(%Scope{} = scope, mission_id, run_id),
    do: FleetPlanner.run(scope, mission_id, run_id)

  @spec continue_draft(Scope.t(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def continue_draft(%Scope{} = scope, mission_id, run_id) do
    with {:ok, %{evidence: evidence}} <- FleetRunReviews.load(scope, mission_id, run_id) do
      FleetRunActions.execute(scope, mission_id, :continue, %{
        "fleet_planning_run_id" => run_id,
        "evidence" => evidence
      })
    end
  end

  @spec draft_state(binary(), binary(), FleetPlanningRun.t()) :: atom()
  def draft_state(organization_id, mission_id, %FleetPlanningRun{} = run) do
    active? = run.lifecycle_state in [:queued, :running]

    cond do
      not active? ->
        run.lifecycle_state

      FleetRunLock.held?(organization_id, mission_id, run.fleet_planning_run_id) ->
        run.lifecycle_state

      run.lifecycle_state == :queued and recent?(run) ->
        :queued

      true ->
        :interrupted
    end
  end

  @doc """
  S5 submit (DECISIONS #27/#28; #257, director 11-19: submit only submits, for members and
  admins alike under either approval setting). `params`: `expected_version`, `note`,
  `acknowledgements` (`[%{requirement_id, reason}]`); `operation_id` is the console's operation
  id. `{:ok, {:submitted, answer}}`, or `{:ok, {:replayed, answer}}` for the same request again;
  `answer` is `{200, body}`. Approving is `approve_plan/4`.
  """
  @spec submit_plan(Scope.t(), binary(), binary(), binary(), map()) ::
          {:ok, {:submitted | :replayed, {pos_integer(), map()}}} | {:error, term()}
  def submit_plan(%Scope{} = scope, mission_id, plan_id, operation_id, params) do
    org = scope.organization_id

    # U36: lock, operation check, expected version, cut-if-sent-back, submit, round and operation
    # record are one transaction (PlanResubmission).
    PlanResubmission.submit(
      scope,
      mission_id,
      plan_id,
      Map.put(params, :operation_id, operation_id),
      &stations_available(org, mission_id, plan_id, &1)
    )
  end

  @doc "#257: an approver's explicit approval of a pending plan. See `PlanApproval.approve/4`."
  def approve_plan(%Scope{} = scope, mission_id, plan_id, params),
    do: PlanApproval.approve(scope, mission_id, plan_id, params)

  @doc """
  #257: the mission's approval setting as the console offers it: `"independent"` (a second
  person approves; ActivationPolicy's separation of duties) or `"direct"`.
  """
  @spec approval_setting(binary(), binary()) :: binary()
  def approval_setting(organization_id, mission_id) do
    if PlanRecords.plan_separation_required?(%{
         organization_id: organization_id,
         mission_id: mission_id
       }),
       do: "independent",
       else: "direct"
  end

  @doc "#257: the plan's latest decision (approval or send back), or nil."
  @spec latest_decision(binary(), binary(), binary()) :: map() | nil
  def latest_decision(organization_id, mission_id, plan_id) do
    organization_id
    |> PlanRecords.list_plan_approvals(mission_id, plan_id)
    |> Enum.max_by(&DateTime.to_unix(&1.decided_at, :microsecond), fn -> nil end)
  end

  # U26: a selected pass at a station that is down or in maintenance blocks submit (degraded
  # only warns). The console reads the conflicts from the plan detail.
  defp stations_available(org, mission_id, plan_id, version) do
    passes = PlanRecords.selected_snapshots(org, mission_id, plan_id, version.version)

    case StationConflicts.check(org, mission_id, passes) do
      %{conflicts: []} -> :ok
      _blocked -> {:error, :contact_plan_not_satisfied}
    end
  end

  @doc """
  S4: adds and removes passes (snapshot ids the plan's runs found) as a new
  plan version; coverage, conflicts and unsatisfied are recomputed by the
  domain. A plan in review returns to draft (the domain's rule).
  """
  @spec edit_plan(Scope.t(), binary(), binary(), pos_integer(), [binary()], [binary()]) ::
          {:ok, ContactPlan.t(), map()} | {:error, term()}
  def edit_plan(%Scope{} = scope, mission_id, plan_id, expected_version, add, remove) do
    with {:ok, _plan, version} <-
           PlanRecords.fetch_plan(scope.organization_id, mission_id, plan_id),
         :ok <- expected(version.version, expected_version) do
      selected =
        ((version.selected_snapshot_ids || []) ++ add)
        |> Enum.uniq()
        |> Enum.reject(&(&1 in remove))

      PlanRecords.new_plan_version(scope, mission_id, plan_id, expected_version, %{
        selected_snapshot_ids: selected,
        locked_snapshot_ids: Enum.reject(version.locked_snapshot_ids || [], &(&1 in remove)),
        rationale: "Edited in the console contact plan"
      })
    end
  end

  @doc """
  S8 re-plan after provider changes: creates a repair (successor) fleet run for
  the run that produced `plan_id`, locking passes already committed; the
  caller runs it off the request with `run_draft/3`. The successor produces a
  **new** candidate plan; apply it with `submit_plan/5`. `window` is
  `{from, to}` or `nil` (now → the end of the source run's horizon).

  The operation is recorded on the successor right after creation (the reviewed
  repair flow has no option for it), so a crash in between can leave an
  unrecorded run; a replay then starts another repair.
  """
  @spec start_repair(Scope.t(), binary(), binary(), {DateTime.t(), DateTime.t()} | nil, binary()) ::
          {:ok, FleetPlanningRun.t(), :created | :replayed} | {:error, term()}
  def start_repair(%Scope{} = scope, mission_id, plan_id, window, operation_id) do
    org = scope.organization_id

    case FleetPlanningRuns.fetch_by_operation(org, mission_id, operation_id) do
      {:ok, run} ->
        {:ok, run, :replayed}

      {:error, :fleet_planning_run_not_found} ->
        with {:ok, source} <- source_run(org, mission_id, plan_id),
             {:ok, reviewed} <-
               FleetRunReviews.load(scope, mission_id, source.fleet_planning_run_id),
             {:ok, %{evidence: evidence}} <-
               FleetRunRepairs.review(scope, reviewed),
             {from, to} = window || {DateTime.utc_now(), source.horizon_end},
             {:ok, receipt} <-
               FleetRunActions.execute(scope, mission_id, :repair, %{
                 "fleet_planning_run_id" => source.fleet_planning_run_id,
                 "evidence" => evidence,
                 "repair" => %{
                   "horizon_start" => DateTime.to_iso8601(from),
                   "horizon_end" => DateTime.to_iso8601(to)
                 }
               }),
             run_id = receipt["fleetPlanningRunId"],
             :ok <- FleetPlanningRuns.claim_operation(org, mission_id, run_id, operation_id),
             {:ok, run} <- FleetPlanningRuns.fetch(org, mission_id, run_id) do
          {:ok, run, :created}
        end
    end
  end

  # qa #30: a repair starts from the chain head, whichever plan of the chain the console names.
  defp source_run(organization_id, mission_id, plan_id),
    do: RepairChain.head_run(organization_id, mission_id, plan_id)

  @doc "Books an approved plan with providers (blocking); holds the plan's execution lock."
  @spec execute_plan(Scope.t(), binary(), binary(), pos_integer(), binary()) ::
          {:ok, map()} | {:error, term()}
  def execute_plan(%Scope{} = scope, mission_id, plan_id, version, content_sha256) do
    FleetRunLock.with_key(execution_key(scope.organization_id, mission_id, plan_id), fn ->
      execute_approved_plan(scope, mission_id, plan_id,
        expected_plan_version: version,
        expected_plan_hash: content_sha256
      )
    end)
  end

  @doc "Accepts an approved plan for execution: its items are recorded, ready to book."
  @spec accept_approved_plan(ApprovedContactPlan.t()) :: :ok | {:error, term()}
  def accept_approved_plan(%ApprovedContactPlan{} = approved_plan),
    do: ContactPlanExecutions.accept(approved_plan)

  @doc "Books an approved plan after checking the expected version and hash (blocking)."
  @spec execute_approved_plan(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, %{plan: struct(), items: [ContactPlanExecutionItem.t()]}} | {:error, term()}
  def execute_approved_plan(%Scope{} = current_scope, mission_id, plan_id, opts \\ []) do
    with {:ok, approved_plan} <-
           ApprovedPlans.fetch(
             current_scope.organization_id,
             mission_id,
             plan_id
           ),
         :ok <- expected_approved_plan(approved_plan, opts),
         :ok <- accept_approved_plan(approved_plan) do
      ContactPlanExecutions.execute(current_scope, mission_id, plan_id, opts)
    end
  end

  defp expected_approved_plan(approved_plan, opts) do
    case {Keyword.fetch(opts, :expected_plan_version), Keyword.fetch(opts, :expected_plan_hash)} do
      {:error, :error} ->
        :ok

      {{:ok, version}, {:ok, hash}}
      when is_integer(version) and is_binary(hash) and
             version == approved_plan.contact_plan_version and
             hash == approved_plan.content_sha256 ->
        :ok

      _ ->
        {:error, :stale_contact_plan_evidence}
    end
  end

  @spec list_plan_execution(binary(), binary(), binary(), pos_integer()) ::
          [ContactPlanExecutionItem.t()]
  def list_plan_execution(organization_id, mission_id, plan_id, version),
    do: ContactPlanExecutions.list(organization_id, mission_id, plan_id, version)

  @doc """
  A plan's lifecycle as operators see it (DECISIONS #52). An `executing` plan that no session
  is executing reads by its unfinished items:

  - `:interrupted` when any were never placed (`pending`/`requesting`). Execute resumes those
    and only re-reads `uncertain` ones; it never re-sends them.
  - `:unconfirmed` when an `uncertain` item (placed, provider hasn't answered) has waited past
    the provider confirmation window, counted from placement (`started_at`, set when the item is
    claimed just before the provider call), so later provider errors don't restart it. It needs
    operator resolution, not Execute.
  - `:executing` when every unfinished item is `uncertain` within the window. Nothing to
    resume; the plan settles when the provider confirms.

  A `partially_reserved` plan reads the same way when no session is executing it (U61, 11-16):
  the execution projection writes `partially_reserved` as soon as one item is reserved, while the
  rest may still be pending. A run that stopped after booking some passes then reads
  `:interrupted`, not booked. With nothing unfinished it stays `:partially_reserved` (the
  failed items have their own resolution).

  Options: `:now`, `:confirmation_window_ms` (default from `:provider_confirmation_window_ms`),
  `:items` (the approved version's execution items, when the caller has read them: nothing is read).
  """
  @spec plan_state(binary(), binary(), binary(), atom(), keyword()) :: atom()
  def plan_state(organization_id, mission_id, plan_id, lifecycle_state, opts \\ [])

  def plan_state(organization_id, mission_id, plan_id, state, opts)
      when state in [:executing, :partially_reserved] do
    if FleetRunLock.key_held?(
         ContactPlanExecutions.execution_key(organization_id, mission_id, plan_id)
       ),
       do: state,
       else: unattended_state(organization_id, mission_id, plan_id, state, opts)
  end

  def plan_state(_organization_id, _mission_id, _plan_id, lifecycle_state, _opts),
    do: lifecycle_state

  @doc """
  `plan_state/5` for a list of plan rows (`%{id, state, approved_version}`), as `%{plan_id => state}`:
  the items of every row that needs them (an `:executing` or `:partially_reserved` plan no session
  is executing) are read in one statement, and the other rows read nothing.
  """
  @spec plan_states(binary(), binary(), [map()], keyword()) :: %{binary() => atom()}
  def plan_states(organization_id, mission_id, rows, opts \\ []) do
    open =
      Enum.filter(rows, fn row ->
        row.state in [:executing, :partially_reserved] and
          not FleetRunLock.key_held?(
            ContactPlanExecutions.execution_key(organization_id, mission_id, row.id)
          )
      end)

    items =
      ContactPlanExecutions.list_for(
        organization_id,
        mission_id,
        for(row <- open, is_integer(row.approved_version), do: {row.id, row.approved_version})
      )

    open_ids = MapSet.new(open, & &1.id)

    Map.new(rows, fn row ->
      state =
        if MapSet.member?(open_ids, row.id),
          do:
            unattended_state(
              organization_id,
              mission_id,
              row.id,
              row.state,
              Keyword.put(opts, :items, Map.get(items, row.id, []))
            ),
          else: row.state

      {row.id, state}
    end)
  end

  defp unattended_state(organization_id, mission_id, plan_id, state, opts) do
    items =
      Keyword.get_lazy(opts, :items, fn -> plan_items(organization_id, mission_id, plan_id) end)

    unfinished =
      items
      |> Enum.filter(&(&1.lifecycle_state in [:pending, :requesting, :uncertain]))

    cond do
      unfinished == [] and state == :partially_reserved -> :partially_reserved
      unfinished == [] -> :interrupted
      Enum.any?(unfinished, &(&1.lifecycle_state != :uncertain)) -> :interrupted
      Enum.any?(unfinished, &PlanRecords.confirmation_overdue?(&1, opts)) -> :unconfirmed
      true -> state
    end
  end

  defp plan_items(organization_id, mission_id, plan_id) do
    case ApprovedPlans.fetch(organization_id, mission_id, plan_id) do
      {:ok, approved} ->
        list_plan_execution(organization_id, mission_id, plan_id, approved.contact_plan_version)

      {:error, _reason} ->
        []
    end
  end

  @doc """
  Resolves an unconfirmed booking by the operator's word (DECISIONS #53); see
  `UnconfirmedBookings.resolve/6`.
  """
  @spec resolve_booking(Scope.t(), binary(), binary(), :booked | :not_booked, map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def resolve_booking(%Scope{} = scope, mission_id, item_id, action, attrs, opts \\ []),
    do: UnconfirmedBookings.resolve(scope, mission_id, item_id, action, attrs, opts)

  @doc "The approved version and hash of a plan, for (re-)execution."
  @spec approved_version(binary(), binary(), binary()) ::
          {:ok, pos_integer(), binary()} | {:error, term()}
  def approved_version(organization_id, mission_id, plan_id) do
    with {:ok, approved} <-
           ApprovedPlans.fetch(organization_id, mission_id, plan_id) do
      {:ok, approved.contact_plan_version, approved.content_sha256}
    end
  end

  @spec approver?(Scope.t(), binary()) :: boolean()
  def approver?(%Scope{} = scope, _mission_id),
    do:
      Policy.authorize(scope, :approve_contact_plans, %{organization_id: scope.organization_id}) ==
        :ok

  defp expected(version, version), do: :ok
  defp expected(_current, _expected), do: {:error, :contact_plan_version_changed}

  defp execution_key(organization_id, mission_id, plan_id),
    do: ContactPlanExecutions.execution_key(organization_id, mission_id, plan_id)

  defp create_draft(scope, mission_id, day, operation_id) do
    fleet_run = %{
      "horizon_start" => day |> DateTime.new!(~T[00:00:00], "Etc/UTC") |> DateTime.to_iso8601(),
      "horizon_end" =>
        day |> Date.add(1) |> DateTime.new!(~T[00:00:00], "Etc/UTC") |> DateTime.to_iso8601(),
      "include_recurring" => true
    }

    with {:ok, %{"evidence" => evidence}} <-
           FleetPlanningStarts.preview(scope, mission_id, %{"fleet_run" => fleet_run})
           |> stringify(),
         {:ok, run, _refs} <-
           FleetPlanningStarts.create(
             scope,
             mission_id,
             %{"fleet_run" => fleet_run, "evidence" => evidence},
             operation_id: operation_id,
             # DECISIONS #78: the day's live single bookings are fixed occupancy.
             occupied:
               Bookings.single_booking_occupancy_document(
                 scope.organization_id,
                 mission_id,
                 fleet_run
               )
           ) do
      {:ok, run, :created}
    else
      # A concurrent request with the same operation won the unique index; answer with its run.
      {:error, :operation_already_claimed} ->
        with {:ok, run} <-
               FleetPlanningRuns.fetch_by_operation(
                 scope.organization_id,
                 mission_id,
                 operation_id
               ),
             do: {:ok, run, :replayed}

      other ->
        other
    end
  end

  defp stringify({:ok, review}) when is_map(review),
    do: {:ok, Map.new(review, fn {key, value} -> {to_string(key), value} end)}

  defp stringify(other), do: other

  defp recent?(%FleetPlanningRun{inserted_at: %DateTime{} = at}),
    do: DateTime.diff(DateTime.utc_now(), at) < @queued_grace_s

  defp recent?(_run), do: false

  @doc "A contact plan's review rounds, newest first (`PlanSubmissions.list/3`)."
  @spec plan_submissions(binary(), binary(), binary()) :: [struct()]
  def plan_submissions(organization_id, mission_id, plan_id),
    do: PlanSubmissions.list(organization_id, mission_id, plan_id)

  @doc "One fleet planning run, scoped to its mission."
  @spec fetch_fleet_run(binary(), binary(), binary()) ::
          {:ok, FleetPlanningRun.t()} | {:error, term()}
  def fetch_fleet_run(organization_id, mission_id, run_id),
    do: FleetPlanningRuns.fetch(organization_id, mission_id, run_id)

  @doc "The most requirements one fleet run may pin."
  @spec maximum_fleet_run_requirements() :: pos_integer()
  def maximum_fleet_run_requirements, do: FleetPlanningRuns.maximum_requirements()

  @doc "The repair chain of `plan_id`: the plan, the repairs applied to it and the bookings they hold."
  @spec load_repair_chain(binary(), binary(), binary(), keyword()) ::
          {:ok, RepairChain.t()} | {:error, :contact_plan_not_found}
  def load_repair_chain(organization_id, mission_id, plan_id, opts \\ []),
    do: RepairChain.load(organization_id, mission_id, plan_id, opts)

  @doc "The bookings of `chain` that were lost (rejected or failed) and are still wanted."
  @spec lost_bookings(RepairChain.t()) :: [struct()]
  def lost_bookings(chain), do: RepairChain.lost_bookings(chain)

  @doc "The run that proposed the head of `plan_id`'s chain: the source a new repair starts from."
  @spec repair_source_run(binary(), binary(), binary(), keyword()) ::
          {:ok, struct()} | {:error, :repair_source_not_found}
  def repair_source_run(organization_id, mission_id, plan_id, opts \\ []),
    do: RepairChain.head_run(organization_id, mission_id, plan_id, opts)

  @doc "What a repair run proposes, for its diff: the bookings it started from and the passes it proposes."
  @spec repair_review_passes(struct()) ::
          %{before: [struct()], after: [struct()], locked: MapSet.t()} | nil
  def repair_review_passes(run), do: RepairChain.review_passes(run)

  @doc "The replacements across the chains of `plan_ids`, keyed by the lost booking they replace."
  @spec repair_replacements(binary(), binary(), [binary()]) :: %{binary() => map()}
  def repair_replacements(organization_id, mission_id, plan_ids),
    do: RepairChain.replacements_for(organization_id, mission_id, plan_ids)

  @doc "The attempt number a repair of `run`'s chain would be (1 for a first repair)."
  @spec next_repair_attempt(binary(), binary(), struct(), keyword()) ::
          {:ok, pos_integer()} | {:error, term()}
  def next_repair_attempt(organization_id, mission_id, run, opts \\ []),
    do: FleetRepairs.next_attempt(organization_id, mission_id, run, opts)

  @doc "The execution items of one plan version, in order."
  @spec execution_items(binary(), binary(), binary(), pos_integer()) :: [struct()]
  def execution_items(organization_id, mission_id, plan_id, plan_version),
    do: ContactPlanExecutions.list(organization_id, mission_id, plan_id, plan_version)

  @doc "A plan's confirmation view: its bookings, execution and what the provider has not confirmed."
  @spec confirmation_detail(binary(), binary(), binary(), keyword()) :: %{
          unconfirmed: map() | nil,
          execution: map() | nil,
          bookings: %{binary() => map()}
        }
  def confirmation_detail(organization_id, mission_id, plan_id, opts \\ []),
    do: PlanConfirmation.detail(organization_id, mission_id, plan_id, opts)

  @doc """
  The approved version and the execution items (with counts) of a plan, from one read, for a caller
  that passes them to `plan_state/5` (`items:`) and `confirmation_detail/4` (`execution:`); see
  `PlanConfirmation.execution/4`.
  """
  def execution_read(organization_id, mission_id, plan_id, opts \\ []),
    do: PlanConfirmation.execution(organization_id, mission_id, plan_id, opts)

  @doc "One booking of a plan's execution, by its snapshot id."
  @spec booking_item(binary(), binary(), binary(), binary()) ::
          {:ok, struct()} | {:error, :booking_not_found}
  def booking_item(organization_id, mission_id, plan_id, snapshot_id),
    do: PlanConfirmation.item(organization_id, mission_id, plan_id, snapshot_id)
end
