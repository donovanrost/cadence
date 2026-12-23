defmodule CadenceWeb.Console.Attention.ActionQueueJSON do
  @moduledoc "Wire shape of the console action queue. Contract: docs/apogee/api/ops.md."

  alias Cadence.Attention.Issues.Contracts.Issue
  alias CadenceWeb.Console.WireValue

  # What every member carries on the wire; the alarm kinds fill the episode facts.
  @member_facts %{
    value: nil,
    first_crossed_at: nil,
    episode_id: nil,
    status: nil,
    acknowledged_by: nil,
    assignee: nil
  }

  @doc """
  The queue from `Cadence.Attention.Issues.load/3` (with `members: true`) and its `resolved`
  entries, named. Each issue's own wire keys are its `fields`; keys it has none of are `nil` / `[]`.
  `meta.unavailable_sources` names the sources that could not be read (`source`, `reason`
  `timeout` or `failed`): the queue is then partial and the console must not show it as complete.
  """
  @spec queue(map(), [map()]) :: map()
  def queue(loaded, resolved) do
    meta = loaded.meta

    %{
      observed_at: loaded.observed_at,
      stale_after_s: Map.get(meta, :stale_after_s),
      failure_lookback_s: Map.get(meta, :failure_lookback_s),
      alarms_truncated: Map.get(meta, :alarms_truncated, false),
      counts: loaded.priorities,
      items: Enum.map(loaded.issues, &item(&1, loaded.members)),
      resolved: resolved,
      missed_pass_horizon_s: Map.get(meta, :missed_pass_horizon_s),
      meta: %{unavailable_sources: Enum.map(loaded.degraded, &unavailable/1)}
    }
  end

  # A source that raised or ran out of time: the queue above is partial without it.
  defp unavailable(%{source: source, reason: reason}),
    do: %{source: source, reason: Atom.to_string(reason)}

  defp item(issue, members) do
    fields = issue.fields

    %{
      id: issue.id,
      priority: issue.priority,
      kind: Atom.to_string(issue.kind),
      state: Atom.to_string(issue.state),
      since: issue.since,
      due_at: issue.due_at,
      count: issue.count,
      member_count: Issue.member_count(issue),
      spacecraft: issue |> named(members) |> Enum.map(&member/1),
      point: Map.get(fields, :point),
      condition: Map.get(fields, :condition),
      source: wire_source(issue),
      acknowledged: Map.get(fields, :acknowledged),
      plane: Map.get(fields, :plane),
      command: Map.get(fields, :command),
      outcome: fields |> Map.get(:outcome) |> atom_text(),
      command_requests: fields |> Map.get(:command_requests, []) |> Enum.map(&request/1),
      command_groups: Map.get(fields, :command_groups, []),
      finding: finding(Map.get(fields, :finding)),
      attention: Map.get(fields, :attention),
      missed_passes: Map.get(fields, :missed_passes),
      next_contact: Map.get(fields, :next_contact),
      station_issue: station_issue(Map.get(fields, :station_issue)),
      event: Map.get(fields, :event),
      change_set: Map.get(fields, :change_set),
      actions: Enum.map(issue.actions, &Atom.to_string/1)
    }
  end

  # An attention issue's wire `source` is its registered source; an alarm's is the episode's.
  defp wire_source(%{kind: :attention} = issue), do: issue.source
  defp wire_source(issue), do: issue.fields |> Map.get(:source) |> atom_text()

  defp atom_text(nil), do: nil
  defp atom_text(value), do: to_string(value)

  # The craft the issue names, in its order, as the directory names them, with the episode facts an
  # alarm adds for each.
  defp named(issue, members) do
    extras = Map.get(issue.fields, :member_extras, %{})

    Enum.flat_map(issue.spacecraft_ids, fn id ->
      case Map.fetch(members, id) do
        {:ok, member} ->
          [@member_facts |> Map.merge(member) |> Map.merge(Map.get(extras, id, %{}))]

        :error ->
          []
      end
    end)
  end

  defp member(member) do
    %{
      member
      | value: WireValue.encode(member.value),
        status: member.status && Atom.to_string(member.status)
    }
  end

  defp request(request), do: %{request | status: to_string(request.status)}

  defp station_issue(nil), do: nil

  defp station_issue(%{window: window} = issue),
    do: %{issue | window: %{window | kind: to_string(window.kind)}}

  defp finding(nil), do: nil

  defp finding(finding) do
    %{
      id: finding.id,
      area: to_string(finding.area),
      severity: to_string(finding.severity),
      cause: to_string(finding.cause),
      title: finding.title,
      body: finding.body,
      affected_count: finding.affected_count,
      fix: finding.fix
    }
  end
end
