defmodule Cadence.Workspace.FleetStatus.QueueSource do
  @moduledoc """
  Freshness issues of the operator's queue, from the fleet read (an attention source of the
  telemetry area; ux U11).

    * `stale`: spacecraft whose telemetry went quiet past the fleet's staleness threshold, one
      **P2** issue per plane (`plane` in the wire fields), state `stale`, since the oldest of
      their last receipts.
    * `never_heard`: spacecraft no telemetry has ever reached, one **P3** issue, state `off`.

  `meta/1` carries `stale_after_s`, the threshold the fleet read judged by.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.{Issue, Query}
  alias Cadence.Workspace.FleetStatus.Members

  @source "fleet_freshness"

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def meta(%Query{} = query), do: %{stale_after_s: fleet(query).stale_after_s}

  @impl true
  def issues(%Query{} = query), do: build(fleet(query).spacecraft)

  @doc "Pure: the freshness issues of the fleet's rows."
  @spec build([map()]) :: [Issue.t()]
  def build(spacecraft), do: stale(spacecraft) ++ never_heard(spacecraft)

  defp fleet(%Query{} = query),
    do: Members.fleet(query.organization_id, query.mission_id, now: query.now)

  defp stale(spacecraft) do
    spacecraft
    |> Enum.filter(&(&1.state == :stale))
    |> Enum.group_by(& &1.plane)
    |> Enum.map(fn {plane, group} ->
      id = "stale:plane:#{plane || "none"}"

      %Issue{
        source: @source,
        key: id,
        id: id,
        kind: :stale,
        priority: 2,
        state: :stale,
        cause_key: id,
        since: group |> Enum.map(& &1.last_received_at) |> min_datetime(),
        count: length(group),
        spacecraft_ids: Enum.map(group, & &1.id),
        fields: %{plane: plane}
      }
    end)
  end

  defp never_heard(spacecraft) do
    case Enum.filter(spacecraft, &(&1.state == :never_heard)) do
      [] ->
        []

      group ->
        [
          %Issue{
            source: @source,
            key: "never_heard",
            id: "never_heard",
            kind: :never_heard,
            priority: 3,
            state: :off,
            cause_key: "never_heard",
            count: length(group),
            spacecraft_ids: Enum.map(group, & &1.id)
          }
        ]
    end
  end

  defp min_datetime(datetimes) do
    case Enum.reject(datetimes, &is_nil/1) do
      [] -> nil
      present -> Enum.min(present, DateTime)
    end
  end
end
