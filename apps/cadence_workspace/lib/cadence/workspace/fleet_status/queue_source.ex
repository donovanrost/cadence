defmodule Cadence.Workspace.FleetStatus.QueueSource do
  @moduledoc """
  Freshness issues of the operator's queue, from `FleetStatus.freshness/3` (an attention source of
  the telemetry area; ux U11): the stale and never-heard spacecraft, not the roster.

    * `stale`: spacecraft whose telemetry went quiet past the fleet's staleness threshold, one
      **P2** issue per plane (`plane` in the wire fields), state `stale`, since the oldest of
      their last receipts.
    * `never_heard`: spacecraft no telemetry has ever reached, one **P3** issue, state `off`.

  Both name their spacecraft as a count and a first page (`Issue.members/2`), counted and paged by
  the store: the stale ones, the longest quiet first; the never-heard ones, by SCID. The full list is the fleet screen filtered by
  state (and plane), a paged read, not part of the issue.

  `meta/1` carries `stale_after_s`, the threshold the fleet read judged by.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.{Issue, Query}
  alias Cadence.Platform.ReadMemo
  alias Cadence.Workspace.FleetStatus

  @source "fleet_freshness"

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def meta(%Query{} = query), do: %{stale_after_s: freshness(query).stale_after_s}

  @impl true
  def issues(%Query{} = query), do: build(freshness(query))

  @doc "Pure: the freshness issues of `FleetStatus.freshness/3`'s answer."
  @spec build(map()) :: [Issue.t()]
  def build(%{stale: stale, never_heard: never_heard}),
    do: stale(stale) ++ never_heard(never_heard)

  defp freshness(%Query{} = query) do
    {:ok, freshness} =
      ReadMemo.fetch({__MODULE__, query.organization_id, query.mission_id}, fn ->
        {:ok, FleetStatus.freshness(query.organization_id, query.mission_id, now: query.now)}
      end)

    freshness
  end

  # One issue per plane: the store counted and paged each (`Directory.grouped_by_plane/4`).
  defp stale(planes) do
    Enum.map(planes, fn %{plane: plane, count: count, since: since, ids: ids} ->
      id = "stale:plane:#{plane || "none"}"

      %Issue{
        source: @source,
        key: id,
        id: id,
        kind: :stale,
        priority: 2,
        state: :stale,
        cause_key: id,
        since: since,
        count: count,
        fields: %{plane: plane}
      }
      |> put_members(ids, count)
    end)
  end

  defp never_heard(%{count: 0}), do: []

  defp never_heard(%{count: count, ids: ids}) do
    [
      %Issue{
        source: @source,
        key: "never_heard",
        id: "never_heard",
        kind: :never_heard,
        priority: 3,
        state: :off,
        cause_key: "never_heard",
        count: count,
        spacecraft_ids: Enum.take(ids, Issue.member_page_size()),
        member_count: count
      }
    ]
  end

  defp put_members(%Issue{} = issue, ids, total),
    do: struct!(issue, Issue.members(ids, total))
end
