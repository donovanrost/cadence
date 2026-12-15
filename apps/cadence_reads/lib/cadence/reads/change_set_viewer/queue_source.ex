defmodule Cadence.Reads.ChangeSetViewer.QueueSource do
  @moduledoc """
  The `change_set_stale` issue of the operator's queue (an attention source of the fleet area;
  BACKLOG §8 8d; ux Changes.md §2: "In Ops, nothing about staging shows, except a Now P3 item when
  a change set has been sitting for more than 24 h"). **P3**, state `off`, at most one per mission:
  the mission's active change set (open or in review) when its oldest staged change was staged more
  than 24 h ago. A set whose changes were all withdrawn has nothing staged and raises nothing.
  """

  @behaviour Cadence.Platform.Attention.Contracts.Source

  alias Cadence.Management.Configuration
  alias Cadence.Platform.Attention.Contracts.{Issue, Query}

  @source "change_set_staging"
  @stale_after_s 24 * 3_600

  @doc "How long a staged change sits before the issue appears (seconds)."
  @spec stale_after_s() :: pos_integer()
  def stale_after_s, do: @stale_after_s

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  # todo(authz): the queue's caller authorized operate_mission; Setup shows the staged set to
  # everyone who can see Setup. Cedar should decide whether Ops viewers see change-set authors.
  @impl true
  def issues(%Query{} = query),
    do:
      issues(Configuration.current(query.organization_id, query.mission_id).change_set, query.now)

  @doc "Pure: the issues for `change_set` (`Configuration.current/2`'s view, or nil) at `now`."
  @spec issues(map() | nil, DateTime.t()) :: [Issue.t()]
  def issues(nil, _now), do: []

  def issues(%{changes: changes} = set, now) do
    case changes |> Enum.map(& &1.staged_at) |> Enum.reject(&is_nil/1) do
      [] ->
        []

      staged ->
        oldest = Enum.min(staged, DateTime)
        if DateTime.diff(now, oldest) > @stale_after_s, do: [stale_issue(set, oldest)], else: []
    end
  end

  defp stale_issue(set, oldest) do
    id = "change_set_stale:#{set.id}"

    %Issue{
      source: @source,
      key: id,
      id: id,
      kind: :change_set_stale,
      priority: 3,
      state: :off,
      cause_key: id,
      since: oldest,
      count: set.staged_count,
      fields: %{
        change_set: %{
          id: set.id,
          state: set.state,
          staged_count: set.staged_count,
          base_revision: set.base_revision,
          opened_at: set.opened_at,
          oldest_staged_at: oldest,
          submitted_at: set.submitted_at,
          authors: set.authors
        }
      }
    }
  end
end
