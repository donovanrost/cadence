defmodule Cadence.Commanding.Commands.QueueSource do
  @moduledoc """
  Command issues of the operator's queue (an attention source of the commanding area; ux U11).

    * `command_failed`: **P1**, state `critical`. Commands whose verification failed or whose
      release is uncertain, inside the failure lookback (`config :cadence_attention,
      :action_queue_failure_lookback_s`, a day by default), grouped by `{command, outcome}`. The
      craft are the commands' targets.
    * `approval`: **P2**, state `caution`. One issue for the command groups awaiting the viewer's
      second GO (not requested by them), however many groups; it names no craft. Every request is a
      group's member, so there is no request-level decision.

  The wire keys are `fields`: `command`, `outcome` and `command_requests` for a failure,
  `command_groups` for an approval. `meta/1` carries the `failure_lookback_s` used.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.{Issue, Query}
  alias Cadence.Commanding.{CommandGroupViews, Commands}
  alias Cadence.Commanding.Queue
  alias Cadence.Fleet.SourceEndpoints

  @source "command_queue"
  @default_failure_lookback_s 86_400
  @failed_statuses [:failed, :indeterminate]
  @approval_limit 100

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def meta(%Query{}), do: %{failure_lookback_s: failure_lookback_s()}

  @impl true
  def issues(%Query{} = query) do
    org = query.organization_id
    lookback_s = failure_lookback_s()

    # Only the requests that can be failed or uncertain inside the window are read, with their
    # own queue entries, releases and verifiers; `failed/4` decides the exact status and window.
    ids =
      Queue.failed_command_request_ids(
        org,
        query.mission_id,
        DateTime.add(query.now, -lookback_s)
      )

    rows = org |> Commands.snapshot_of(query.mission_id, ids) |> Map.fetch!(:rows)

    endpoints =
      SourceEndpoints.spacecraft_for_source_endpoints(
        org,
        query.mission_id,
        Enum.map(rows, & &1.target)
      )

    failed(rows, query.now, lookback_s, endpoints) ++ approval(awaiting_groups(query))
  end

  # The groups awaiting the viewer's second GO, chosen in SQL (`Search.page`'s `awaiting_me`),
  # so no group of another state is read and no member of any group is.
  defp awaiting_groups(query) do
    {:ok, %{groups: groups}} =
      CommandGroupViews.page(query.organization_id, query.mission_id, query.viewer_user_id,
        states: [:approval_pending],
        awaiting_me: true,
        limit: @approval_limit
      )

    groups
  end

  @doc "Lookback for failed commands, in seconds."
  @spec failure_lookback_s() :: pos_integer()
  def failure_lookback_s,
    do:
      Application.get_env(
        :cadence_attention,
        :action_queue_failure_lookback_s,
        @default_failure_lookback_s
      )

  @doc "Pure: the failed-command issues of `rows` (`Commands.snapshot/3`'s) at `now`; `endpoints` is target to craft."
  @spec failed([map()], DateTime.t(), pos_integer(), %{binary() => binary()}) :: [Issue.t()]
  def failed(rows, now, lookback_s, endpoints) do
    cutoff = DateTime.add(now, -lookback_s)

    rows
    |> Enum.filter(&recent_failure?(&1, cutoff))
    |> Enum.group_by(&{&1.command_id, &1.status})
    |> Enum.map(fn {{command_id, status}, group} ->
      group = Enum.sort_by(group, & &1.occurred_at, DateTime)
      id = "command_failed:#{status}:#{command_id}"

      %Issue{
        source: @source,
        key: id,
        id: id,
        kind: :command_failed,
        priority: 1,
        state: :critical,
        cause_key: id,
        since: hd(group).occurred_at,
        count: length(group),
        spacecraft_ids:
          group
          |> Enum.map(&Map.get(endpoints, &1.target))
          |> Enum.reject(&is_nil/1)
          |> Enum.uniq(),
        fields: %{
          command: %{id: command_id, name: hd(group).command_name},
          outcome: status,
          command_requests: Enum.map(group, &request_ref(&1, endpoints))
        }
      }
    end)
  end

  defp recent_failure?(row, cutoff) do
    row.status in @failed_statuses and not is_nil(row.occurred_at) and
      DateTime.compare(row.occurred_at, cutoff) != :lt
  end

  @doc "Pure: the one issue for the command `groups` awaiting the viewer (none for no group)."
  @spec approval([map()]) :: [Issue.t()]
  def approval(groups) do
    case groups do
      [] ->
        []

      groups ->
        [
          %Issue{
            source: @source,
            key: "approval:viewer",
            id: "approval:viewer",
            kind: :approval,
            priority: 2,
            state: :caution,
            cause_key: "approval:viewer",
            since: groups |> Enum.map(& &1.requested_at) |> min_datetime(),
            count: length(groups),
            fields: %{
              command_groups:
                Enum.map(
                  groups,
                  &Map.take(&1, [
                    :id,
                    :title,
                    :member_count,
                    :target_count,
                    :requested_by,
                    :requested_at
                  ])
                )
            }
          }
        ]
    end
  end

  defp request_ref(row, endpoints) do
    %{
      id: row.command_request_id,
      command_name: row.command_name,
      target: %{id: row.target, name: row.target_name},
      spacecraft_id: Map.get(endpoints, row.target),
      requested_by: row.requested_by,
      requested_at: row.requested_at,
      status: row.status,
      occurred_at: row.occurred_at
    }
  end

  defp min_datetime(datetimes) do
    case Enum.reject(datetimes, &is_nil/1) do
      [] -> nil
      present -> Enum.min(present, DateTime)
    end
  end
end
