defmodule CadenceWeb.Console.ContactPlanning.ContactPlanController do
  @moduledoc """
  Contact plan reads for scheduling (S6 list, plan detail with demand).
  Contract: docs/apogee/api/scheduling.md.
  """

  use CadenceWeb, :controller

  alias Cadence.ContactPlanning.{ContactPlanOverview, PlanAlternatives, PlanningSetup}
  alias Cadence.ContactPlanning.ContactRequirements
  alias Cadence.ContactPlanning.Planner
  alias Cadence.ContactPlanning.Plans.Contracts.ContactPlan
  alias Cadence.Platform.Policy
  alias CadenceWeb.Console.ContactPlanning.{ContactPlanWrites, PlanDetail}
  alias CadenceWeb.Console.Fleet.ConfigJSON
  alias CadenceWeb.Console.Problem

  @states Map.new(ContactPlan.states(), &{Atom.to_string(&1), &1})
  # Derived states (§Plan states): the stored state doesn't say, so they filter after deriving.
  @derived %{"interrupted" => :interrupted, "unconfirmed" => :unconfirmed}

  def index(conn, params) do
    with {:ok, day} <- day(params["day"]),
         {:ok, state} <- state(params["state"]) do
      derived? = state in Map.values(@derived)
      stored = if derived?, do: nil, else: state

      # #257: one read of the mission's approval setting for every row.
      setting = PlanDetail.approval_setting(conn)

      plans =
        org_id(conn)
        |> ContactPlanOverview.list(mission_id(conn), %{day: day, state: stored})
        |> Enum.filter(&(not derived? or &1.state == state))
        |> Enum.map(&Map.put(&1, :approval_setting, setting))

      # U28: repair proposals come apart from the plans, so K1 picks the base plan and points to
      # its repair.
      {proposals, base} = Enum.split_with(plans, &(&1.repair_of != nil))
      json(conn, %{data: ConfigJSON.encode(%{plans: base, repair_proposals: proposals})})
    else
      {:error, details} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  @doc """
  The plan K1 opens for `?day=` (the rule is `ContactPlanOverview.plan_of_day/1`), in the shape of
  `show`, so the console reads it beside the day's plans and not after them: `{plan: detail | nil}`.
  """
  def current(conn, params) do
    with {:ok, day} when not is_nil(day) <- day(params["day"]),
         {:ok, version} <- version(params["version"]) do
      rows =
        org_id(conn)
        |> ContactPlanOverview.list(mission_id(conn), %{day: day, state: nil})

      render_current(conn, ContactPlanOverview.plan_of_day(rows), version)
    else
      {:ok, nil} -> Problem.respond(conn, :invalid_params, %{day: "is required"})
      {:error, details} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  defp render_current(conn, nil, _version), do: json(conn, %{data: %{plan: nil}})

  defp render_current(conn, %{id: plan_id}, version) do
    case ContactPlanOverview.plan_with_records(org_id(conn), mission_id(conn), plan_id, version) do
      {:ok, plan, records} ->
        json(conn, %{data: ConfigJSON.encode(%{plan: PlanDetail.build(conn, plan, records)})})

      {:error, :plan_not_found} ->
        Problem.respond(conn, :plan_not_found)
    end
  end

  def show(conn, %{"plan_id" => plan_id} = params) do
    with {:ok, version} <- version(params["version"]),
         {:ok, plan, records} <-
           ContactPlanOverview.plan_with_records(org_id(conn), mission_id(conn), plan_id, version) do
      json(conn, %{data: ConfigJSON.encode(PlanDetail.build(conn, plan, records))})
    else
      {:error, :plan_not_found} -> Problem.respond(conn, :plan_not_found)
      {:error, details} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  @doc """
  A page of the plan's passes, for those after the first page `show` carries
  (`?version=`, `?offset=`, `?limit=`): `{passes, passes_page}`.
  """
  def passes(conn, %{"plan_id" => plan_id} = params) do
    with {:ok, version} <- version(params["version"]),
         {:ok, offset} <- count(params["offset"], :offset, 0),
         {:ok, limit} <- count(params["limit"], :limit, 500),
         {:ok, page} <-
           ContactPlanOverview.passes_page(org_id(conn), mission_id(conn), plan_id, version,
             offset: offset,
             limit: limit
           ) do
      json(conn, %{data: ConfigJSON.encode(PlanDetail.with_bookings(conn, plan_id, page))})
    else
      {:error, :plan_not_found} -> Problem.respond(conn, :plan_not_found)
      {:error, details} -> Problem.respond(conn, :invalid_params, details)
    end
  end

  defp count(nil, _key, default), do: {:ok, default}

  defp count(value, key, _default) do
    case Integer.parse(to_string(value)) do
      {n, ""} when n >= 0 -> {:ok, n}
      _invalid -> {:error, %{key => "must be a non-negative integer"}}
    end
  end

  @doc """
  Whether drafting is possible (policy + requirements), before offering Draft, plus (U52) the template fan-out Start would count for `?day=` (UTC,
  default today) against the 50,000 limit, and the templates its per-run cap cuts short.
  """
  def setup(conn, params) do
    case day(params["day"]) do
      {:ok, day} ->
        setup =
          org_id(conn)
          |> PlanningSetup.setup(mission_id(conn))
          |> Map.put(:template_requirements_estimate, estimate(conn, day || Date.utc_today()))

        json(conn, %{data: ConfigJSON.encode(%{setup: setup})})

      {:error, details} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  # null when there's nothing to count (no active template) or no estimate.
  defp estimate(conn, day) do
    case Planner.draft_template_estimate(
           conn.assigns.current_scope,
           mission_id(conn),
           day
         ) do
      {:ok, %{count: 0, capped: []}} ->
        nil

      {:ok, %{count: count, limit: limit, capped: capped}} ->
        names = template_names(conn, capped)

        %{
          count: count,
          limit: limit,
          capped:
            Enum.map(capped, fn cut ->
              %{
                template: %{id: cut.template_id, name: Map.get(names, cut.template_id)},
                limit: cut.limit,
                last_at: cut.last_at
              }
            end)
        }

      _unavailable ->
        nil
    end
  end

  defp template_names(_conn, []), do: %{}

  defp template_names(conn, _capped) do
    org_id(conn)
    |> ContactRequirements.list_templates(mission_id(conn))
    |> Map.new(&{&1.id, &1.name})
  end

  @doc "Contact demand for a UTC day without a plan (S2)."
  def demand(conn, params) do
    case day(params["day"]) do
      {:ok, %Date{} = day} ->
        json(conn, %{
          data: ConfigJSON.encode(PlanningSetup.demand(org_id(conn), mission_id(conn), day))
        })

      {:ok, nil} ->
        Problem.respond(conn, :invalid_params, %{day: "is required (YYYY-MM-DD)"})

      {:error, details} ->
        Problem.respond(conn, :invalid_params, details)
    end
  end

  @doc "S4: add/remove passes as a new plan version; returns the new plan detail."
  def edit(conn, %{"plan_id" => plan_id} = params) do
    with {:ok, version} <- positive(params["expected_version"], :expected_version),
         {:ok, add} <- ids(params["add"], :add),
         {:ok, remove} <- ids(params["remove"], :remove),
         {:ok, _plan, new_version} <-
           Planner.edit_plan(scope(conn), mission_id(conn), plan_id, version, add, remove),
         {:ok, plan, records} <-
           ContactPlanOverview.plan_with_records(
             org_id(conn),
             mission_id(conn),
             plan_id,
             new_version.version
           ) do
      json(conn, %{data: ConfigJSON.encode(PlanDetail.build(conn, plan, records))})
    else
      {:error, details} when is_map(details) ->
        Problem.respond(conn, :invalid_params, details)

      {:error, :contact_plan_version_changed} ->
        Problem.respond(conn, :plan_changed)

      {:error, reason} when reason in [:contact_plan_not_found, :plan_not_found] ->
        Problem.respond(conn, :plan_not_found)

      {:error, reason} when is_atom(reason) ->
        Problem.respond(conn, :plan_not_editable, %{reason: Atom.to_string(reason)})

      _other ->
        Problem.respond(conn, :plan_not_editable)
    end
  end

  @doc "S4: unselected opportunities for one spacecraft with their effect if added."
  def alternatives(conn, %{"plan_id" => plan_id} = params) do
    with spacecraft_id when is_binary(spacecraft_id) and spacecraft_id != "" <-
           params["spacecraft_id"],
         {:ok, result} <-
           PlanAlternatives.load(org_id(conn), mission_id(conn), plan_id, spacecraft_id) do
      json(conn, %{data: ConfigJSON.encode(result)})
    else
      {:error, :plan_not_found} -> Problem.respond(conn, :plan_not_found)
      _missing -> Problem.respond(conn, :invalid_params, %{spacecraft_id: "is required"})
    end
  end

  defp ids(nil, _key), do: {:ok, []}

  defp ids(list, key) when is_list(list) do
    if Enum.all?(list, &is_binary/1),
      do: {:ok, list},
      else: {:error, %{key => "must be a list of snapshot ids"}}
  end

  defp ids(_value, key), do: {:error, %{key => "must be a list of snapshot ids"}}

  @doc """
  S5: submit a draft for approval (#257, director 11-19: submit only submits, for everyone under
  either approval setting; approving is `POST .../approve`). See scheduling.md.
  """
  def submit(conn, %{"plan_id" => plan_id} = params) do
    with {:ok, submit} <- ContactPlanWrites.submit_params(params),
         {:ok, {kind, answer}} <-
           Planner.submit_plan(
             scope(conn),
             mission_id(conn),
             plan_id,
             submit.operation_id,
             submit
           ) do
      ContactPlanWrites.answer(conn, kind, answer)
    else
      {:error, reason} -> ContactPlanWrites.refuse(conn, plan_id, reason)
    end
  end

  @doc "Re-executes an approved plan whose execution was interrupted (idempotent per item)."
  def execute(conn, %{"plan_id" => plan_id}) do
    with :ok <- may_execute(conn),
         {:ok, plan} <- ContactPlanOverview.plan(org_id(conn), mission_id(conn), plan_id),
         # #268: first, whatever the plan's state: past its day nothing can be booked.
         :ok <- day_open(plan, DateTime.utc_now()),
         true <-
           PlanDetail.effective_state(conn, plan).state in [:interrupted, :approved] or
             :not_resumable,
         {:ok, version, sha} <-
           Planner.approved_version(org_id(conn), mission_id(conn), plan_id) do
      ContactPlanWrites.start_execution(conn, plan_id, version, sha)
      conn |> put_status(:accepted) |> json(%{data: %{plan_id: plan_id, state: :executing}})
    else
      {:error, :forbidden} -> Problem.respond(conn, :forbidden)
      {:error, :plan_not_found} -> Problem.respond(conn, :plan_not_found)
      :not_resumable -> Problem.respond(conn, :plan_not_resumable)
      {:day_ended, day} -> Problem.respond(conn, :contact_plan_day_ended, %{day: day})
      {:error, _reason} -> Problem.respond(conn, :plan_not_resumable)
    end
  end

  # #268: a plan's day is its window's UTC start date (as K1 and Now group plans). Execute refuses
  # once the UTC date of its last pass (window.to) has passed too, so a plan crossing midnight stays
  # bookable while its later passes are (ca-security, domain). `day` names the plan's day.
  defp day_open(%{window: %{from: %DateTime{} = from, to: %DateTime{} = to}}, %DateTime{} = now) do
    if Date.compare(DateTime.to_date(now), DateTime.to_date(to)) == :gt,
      do: {:day_ended, from |> DateTime.to_date() |> Date.to_iso8601()},
      else: :ok
  end

  defp day_open(_plan, _now), do: :ok

  # The capability execution enforces (ContactPlanExecutions: a person needs :operate_mission),
  # checked at the request so a refused caller gets 403, not a 202 and a run that fails later.
  # A service identity's automation grant is still checked by the run itself.
  defp may_execute(conn) do
    case scope(conn) do
      %{actor_kind: :service} ->
        :ok

      scope ->
        Policy.authorize(scope, :operate_mission, %{
          organization_id: scope.organization_id,
          mission_id: mission_id(conn)
        })
    end
  end

  defp positive(value, _key) when is_integer(value) and value > 0, do: {:ok, value}
  defp positive(_value, key), do: {:error, %{key => "is required (positive integer)"}}

  defp scope(conn), do: conn.assigns.current_scope

  defp day(nil), do: {:ok, nil}

  defp day(value) do
    case Date.from_iso8601(to_string(value)) do
      {:ok, date} -> {:ok, date}
      _invalid -> {:error, %{day: "must be YYYY-MM-DD"}}
    end
  end

  defp state(nil), do: {:ok, nil}

  defp state(value) do
    case Map.fetch(Map.merge(@states, @derived), value) do
      {:ok, state} ->
        {:ok, state}

      :error ->
        {:error,
         %{
           state:
             "must be one of #{@states |> Map.merge(@derived) |> Map.keys() |> Enum.sort() |> Enum.join(", ")}"
         }}
    end
  end

  defp version(nil), do: {:ok, nil}

  defp version(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} when n > 0 -> {:ok, n}
      _invalid -> {:error, %{version: "must be a positive integer"}}
    end
  end

  defp org_id(conn), do: conn.assigns.current_scope.organization_id
  defp mission_id(conn), do: conn.assigns.current_mission.mission_id
end
