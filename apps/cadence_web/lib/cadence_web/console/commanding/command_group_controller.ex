defmodule CadenceWeb.Console.Commanding.CommandGroupController do
  @moduledoc """
  Command groups (M16 / M18 / M20, O4). Contract: docs/apogee/api/commanding.md.
  The requester, approver and aborting operator are always the session user.
  """

  use CadenceWeb, :controller

  import Cadence.Platform.Params, only: [blank_to_nil: 1]

  alias Cadence.Commanding.CommandGroups, as: ControlCommandGroups
  alias Cadence.Commanding.Requests, as: ManagementCommanding
  alias Cadence.Commanding.Requests.Contracts.CommandPolicy

  alias Cadence.Commanding.CommandGroupViews.{Page, Rows, Tabs, YourGo}

  alias Cadence.Commanding.{
    CommandEndpoints,
    CommandGroupViews,
    CommandPreflight,
    PassUplink,
    VerifierSeries
  }

  alias CadenceWeb.Console.Commanding.{
    CommandGroupJSON,
    CommandGroupListParams,
    CommandGroupParams,
    CommandGroupProblems
  }

  def preflight(conn, params) do
    with {:ok, draft} <- CommandGroupParams.draft(params),
         {:ok, preflight} <- CommandPreflight.run(org(conn), mission(conn), actor(conn), draft) do
      json(conn, %{data: CommandGroupJSON.preflight(preflight)})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  def create(conn, params) do
    operation_id = blank_to_nil(params["operation_id"])

    with {:ok, draft} <- CommandGroupParams.draft(params),
         {:ok, draft_revision} <- CommandGroupParams.draft_revision(params),
         {:ok, acks} <- CommandGroupParams.acknowledged_holds(params),
         {:ok, accepted, validation} <- holds_satisfied(conn, draft, acks, operation_id),
         {:ok, group} <-
           ControlCommandGroups.submit(
             conn.assigns.current_scope,
             mission(conn),
             draft,
             [
               preflight_digest: params["preflight_digest"],
               operation_id: operation_id,
               hold_acks: accepted,
               draft_revision: draft_revision
             ] ++ validation
           ),
         {:ok, view} <-
           CommandGroupViews.get(org(conn), mission(conn), group.command_group_id, viewer(conn)) do
      conn |> put_status(:created) |> json(%{data: CommandGroupJSON.show_first_page(view)})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  # DECISIONS #60: HOLDs hold. Every HOLD in the current preflight is either acknowledged (key and
  # hold_basis match, with a note) or refuses the submit. A replay of a known operation skips this,
  # so it still answers 409 duplicate_operation (U20).
  defp holds_satisfied(conn, draft, acks, operation_id) do
    with :new <- replay(conn, operation_id),
         {:ok, preflight} <- CommandPreflight.run(org(conn), mission(conn), actor(conn), draft) do
      case CommandPreflight.holds(preflight, acks) do
        %{unsatisfied: [], accepted: accepted} ->
          # The submit reuses what this preflight validated (#1051), when it did validate.
          reuse = validation_reuse(preflight)

          {:ok, Enum.map(accepted, &Map.put(&1, :preflight_digest, preflight.digest)), reuse}

        %{unsatisfied: holds} ->
          {:error, {:holds_unacknowledged, holds}}
      end
    else
      :replay -> {:ok, [], []}
      {:error, reason} -> {:error, reason}
    end
  end

  # DECISIONS #61: a GO re-runs the review preflight. Hard HOLDs refuse. An ackable HOLD carries the
  # submitter's acknowledgement while its basis is unchanged; a new or changed one needs the
  # approver's own (returned here to be recorded as the approver's event).
  defp go_holds_satisfied(conn, id, %{kind: kind}, acks) when kind in [:go, :go_excluding] do
    with {:ok, %{state: :approval_pending} = group} <-
           ControlCommandGroups.fetch(org(conn), mission(conn), id),
         {:ok, preflight} <- CommandPreflight.review(org(conn), mission(conn), group) do
      carried =
        for %{kind: :hold_acknowledged, payload: payload} <-
              Rows.events(mission(conn), id, kinds: ["hold_acknowledged"]),
            do: %{key: payload["key"], hold_basis: payload["hold_basis"], carried: true}

      case CommandPreflight.holds(preflight, carried ++ acks) do
        %{unsatisfied: [], accepted: accepted} ->
          {:ok,
           accepted
           |> Enum.reject(&Map.get(&1, :carried))
           |> Enum.map(&Map.put(&1, :preflight_digest, preflight.digest))}

        %{unsatisfied: holds} ->
          {:error, {:holds_unacknowledged, holds}}
      end
    else
      # Not pending (or gone): the decision itself answers.
      {:ok, _decided} -> {:ok, []}
      {:error, :command_group_not_found} -> {:ok, []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp go_holds_satisfied(_conn, _id, _decision, _acks), do: {:ok, []}

  defp validation_reuse(preflight) do
    case Map.get(preflight, :request_validation) do
      nil -> []
      validation -> [request_validation: validation]
    end
  end

  defp replay(_conn, nil), do: :new

  defp replay(conn, operation_id) do
    case CommandGroupViews.fetch_by_operation(org(conn), mission(conn), operation_id) do
      {:ok, _group} -> :replay
      {:error, _none} -> :new
    end
  end

  def index(conn, %{"operation_id" => operation_id}) when is_binary(operation_id) do
    case CommandGroupViews.fetch_by_operation(org(conn), mission(conn), operation_id) do
      {:ok, group} -> json(conn, %{data: %{groups: [CommandGroupJSON.summary(group)]}})
      {:error, :command_group_not_found} -> json(conn, %{data: %{groups: []}})
    end
  end

  # U69 A5: searched (q, target, stage), filtered in SQL and paged by cursor.
  def index(conn, params) do
    with {:ok, opts} <- CommandGroupListParams.parse(params),
         {:ok, page} <- CommandGroupViews.page(org(conn), mission(conn), viewer(conn), opts) do
      groups = with_uplink(conn, page.groups)

      json(conn, %{
        data: %{groups: Enum.map(groups, &CommandGroupJSON.summary/1)},
        meta: %{next_cursor: page.next_cursor, counts: tab_counts(conn, opts)}
      })
    else
      {:error, :invalid_cursor} ->
        CommandGroupProblems.respond(
          conn,
          {:error, {:invalid_params, %{cursor: "is not a valid cursor"}}}
        )

      error ->
        CommandGroupProblems.respond(conn, error)
    end
  end

  # QA-11701 (R124): the phone's "Your GO" in one read. `target` is a spacecraft id or `scid:<n>`
  # (resolved by SpacecraftRef); `data` is null when nothing awaits the viewer on that craft, else
  # the request as `show` renders it, its re-check as `review_preflight` does, and its HOLD
  # acknowledgements as `events?kind=hold_acknowledged` does.
  def awaiting_go(conn, params) do
    with {:ok, spacecraft_id} <- awaiting_target(params),
         {:ok, found} <-
           YourGo.for_spacecraft(org(conn), mission(conn), viewer(conn), spacecraft_id) do
      json(conn, %{data: found && awaiting_go_body(conn, found)})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  defp awaiting_target(params) do
    case blank_to_nil(params["target"]) do
      nil -> {:error, {:invalid_params, %{"target" => "is required"}}}
      id -> {:ok, id}
    end
  end

  defp awaiting_go_body(conn, %{view: view, review: review, holds: holds}) do
    [view] = with_uplink(conn, [view])

    %{
      group: CommandGroupJSON.show_first_page(view),
      review: CommandGroupJSON.preflight(review),
      holds: CommandGroupJSON.events(holds)
    }
  end

  # R80: the groups with commands still queued, under the pass each waits on; no progress.
  def waiting(conn, _params) do
    waiting = PassUplink.waiting(org(conn), mission(conn), limit: 100)

    json(conn, %{
      data: %{passes: waiting.passes, unplaced: waiting.unplaced},
      meta: %{groups: waiting.groups, more: waiting.more}
    })
  end

  # R55: what each tab holds, over every group of the mission, read with the first page of a
  # tabbed list (`tab=`, no cursor): the console says its counts and its "nothing awaits your GO"
  # from these, not from the pages it has loaded. Other reads carry `counts: null`.
  defp tab_counts(conn, opts) do
    if opts[:tab] && is_nil(opts[:cursor]),
      do: conn |> org() |> Tabs.counts(mission(conn), viewer(conn))
  end

  def show(conn, %{"command_group_id" => id}) do
    case CommandGroupViews.get(org(conn), mission(conn), id, viewer(conn)) do
      {:ok, view} ->
        [view] = with_uplink(conn, [view])
        json(conn, %{data: CommandGroupJSON.show_first_page(view)})

      error ->
        CommandGroupProblems.respond(conn, error)
    end
  end

  # #795: a group's targets and its events, a page at a time, under show's own authorization.
  # `stage` and `q` filter the targets; a cursor of another group, mission or list is a 422.
  def targets(conn, %{"command_group_id" => id} = params) do
    with {:ok, group} <- ControlCommandGroups.fetch(org(conn), mission(conn), id),
         {:ok, page} <- Page.targets(org(conn), mission(conn), group, params) do
      json(conn, %{
        data: %{targets: CommandGroupJSON.targets(page.targets)},
        meta: %{total: page.total, next_cursor: page.next_cursor}
      })
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  def events(conn, %{"command_group_id" => id} = params) do
    with {:ok, group} <- ControlCommandGroups.fetch(org(conn), mission(conn), id),
         {:ok, page} <- Page.events(mission(conn), group, params) do
      json(conn, %{
        data: %{events: CommandGroupJSON.events(page.events)},
        meta: %{total: page.total, next_cursor: page.next_cursor}
      })
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  # U33: the pass a queued, unfinished group releases on, with its live uplink readiness.
  defp with_uplink(conn, groups) do
    waiting = for %{state: :queued, finished: false, id: id} <- groups, do: id
    uplink = PassUplink.for_groups(org(conn), mission(conn), waiting)
    Enum.map(groups, &Map.put(&1, :uplink, Map.get(uplink, &1.id)))
  end

  @doc "M26: what Uplink U2 plots. `?targets=` (comma list of spacecraft ids) picks up to 100."
  def verifier_series(conn, %{"command_group_id" => id} = params) do
    case VerifierSeries.load(org(conn), mission(conn), id,
           target_ids: target_ids(params["targets"]),
           # U2: plot this point (one of points[]); else the first.
           point: point_param(params["point"])
         ) do
      {:ok, series} -> json(conn, %{data: CommandGroupJSON.verifier_series(series)})
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  defp target_ids(value) when is_binary(value) and value != "",
    do: value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

  defp target_ids(_value), do: nil

  defp point_param(value) when is_binary(value) and value != "", do: String.trim(value)
  defp point_param(_value), do: nil

  def review_preflight(conn, %{"command_group_id" => id}) do
    with {:ok, group} <- ControlCommandGroups.fetch(org(conn), mission(conn), id),
         {:ok, preflight} <- CommandPreflight.review(org(conn), mission(conn), group) do
      json(conn, %{data: CommandGroupJSON.preflight(preflight)})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  def decision(conn, %{"command_group_id" => id} = params) do
    with {:ok, decision} <- CommandGroupParams.decision(params),
         {:ok, acks} <- CommandGroupParams.acknowledged_holds(params),
         {:ok, hold_acks} <- go_holds_satisfied(conn, id, decision, acks),
         {:ok, group} <-
           ControlCommandGroups.decide(
             conn.assigns.current_scope,
             mission(conn),
             id,
             Map.put(decision, :hold_acks, hold_acks)
           ) do
      json(conn, %{data: CommandGroupJSON.decision_summary(group)})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  def abort(conn, %{"command_group_id" => id} = params) do
    with {:ok, reason} <- CommandGroupParams.note(params, "reason"),
         {:ok, _group} <-
           ControlCommandGroups.abort(conn.assigns.current_scope, mission(conn), id, reason) do
      show(conn, %{"command_group_id" => id})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  def add_note(conn, %{"command_group_id" => id} = params) do
    with {:ok, note} <- CommandGroupParams.note(params, "note"),
         :ok <-
           ControlCommandGroups.add_note(conn.assigns.current_scope, mission(conn), id, note) do
      show(conn, %{"command_group_id" => id})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  def cancel_request(conn, %{"command_request_id" => id} = params) do
    with {:ok, reason} <- CommandGroupParams.note(params, "reason"),
         {:ok, result} <-
           ControlCommandGroups.cancel_request(
             conn.assigns.current_scope,
             mission(conn),
             id,
             reason
           ) do
      json(conn, %{data: %{command_request_id: result.command_request_id, state: "canceled"}})
    else
      error -> CommandGroupProblems.respond(conn, error)
    end
  end

  # POST with `spacecraft_ids` in the body: a fleet's ids don't fit in a URL. (The GET with a
  # comma list stays until the console moves off it.) More ids than the size guard is a 422 naming
  # the bound, never a silent cut.
  def endpoints(conn, params) do
    case CommandGroupParams.spacecraft_ids(params) do
      {:ok, ids} ->
        endpoints = CommandEndpoints.for_spacecraft(org(conn), mission(conn), ids)
        json(conn, %{data: CommandGroupJSON.endpoints(endpoints)})

      error ->
        CommandGroupProblems.respond(conn, error)
    end
  end

  def policies(conn, _params) do
    json(conn, %{
      data:
        CommandGroupJSON.policies(
          CommandPolicy.policies(ManagementCommanding.fleet_reach_threshold())
        )
    })
  end

  defp org(conn), do: conn.assigns.current_scope.organization_id
  defp mission(conn), do: conn.assigns.current_mission.mission_id

  defp viewer(conn),
    do: conn.assigns.current_scope.user && conn.assigns.current_scope.user.user_id

  defp actor(conn), do: %{"actor_kind" => "user", "user_id" => viewer(conn)}
end
