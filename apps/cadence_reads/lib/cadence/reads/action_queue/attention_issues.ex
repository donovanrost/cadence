defmodule Cadence.Reads.ActionQueue.AttentionIssues do
  @moduledoc """
  Attention issues as queue rows (DECISIONS #54, ux U31): the mission's
  `Cadence.Platform.Attention` issues, one queue row each and never grouped, with their spacecraft
  named as the fleet read names them (a craft that left the fleet, archived, still has a name from
  the attention directory), and the resolutions as the console's `resolved` entries.

  Priority, state and `due_at` are each source's own (see `Cadence.Reads.AttentionIssue`). An
  interim of the attention move (S4): the queue kinds become sources of their own in S4b.
  """

  alias Cadence.Platform.Attention
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Reads.ActionQueue.Item
  alias Cadence.Reads.AttentionObject

  @doc "Loads the attention issues and builds the rows; none when unavailable."
  @spec load(Scope.t(), binary(), map(), DateTime.t()) :: %{items: [map()], resolved: [map()]}
  def load(%Scope{} = scope, mission_id, fleet, now) do
    case Attention.load(scope, mission_id, now: now) do
      {:ok, %{issues: [], resolved: []}} ->
        %{items: [], resolved: []}

      {:ok, %{issues: issues, resolved: resolved}} ->
        org = scope.organization_id
        members = members(org, mission_id, fleet, issues)
        names = AttentionObject.lookups(org, mission_id)

        %{
          items: Enum.map(issues, &item(&1, members)),
          resolved: Enum.map(resolved, &AttentionObject.resolved(&1, names))
        }

      {:error, _reason} ->
        %{items: [], resolved: []}
    end
  end

  defp item(issue, members) do
    Item.new(%{
      id: issue.id,
      priority: issue.priority,
      kind: :attention,
      state: issue.state,
      source: issue.source,
      since: issue.since,
      due_at: issue.due_at,
      count: 1,
      spacecraft: Enum.flat_map(issue.spacecraft_ids, &List.wrap(Map.get(members, &1))),
      attention: issue.fields.attention
    })
  end

  defp members(org, mission_id, fleet, issues) do
    wanted = issues |> Enum.flat_map(& &1.spacecraft_ids) |> MapSet.new()

    in_fleet =
      fleet.spacecraft
      |> Enum.filter(&MapSet.member?(wanted, &1.id))
      |> Map.new(&{&1.id, Item.member(&1)})

    outside =
      org
      |> Attention.names(mission_id, Enum.reject(wanted, &Map.has_key?(in_fleet, &1)))
      |> Map.new(fn {id, craft} ->
        {id,
         Item.member(%{
           id: id,
           name: craft.name,
           scid: craft.scid,
           plane: nil,
           stale: nil,
           last_received_at: nil,
           violating_points: nil
         })}
      end)

    Map.merge(outside, in_fleet)
  end
end
