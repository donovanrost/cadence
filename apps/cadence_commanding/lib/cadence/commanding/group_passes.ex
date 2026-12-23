defmodule Cadence.Commanding.GroupPasses do
  @moduledoc """
  The pass each command group waits for (#58). Requests queue per source-endpoint lane, not
  per contact: a release goes out on the target spacecraft's live uplink pass. So a group's
  `contact` is its spacecraft's live pass (any readiness), and `next_contact` the next booked
  pass that can command after it. Both carry `ground_station_ref`, `starts_at`/`ends_at`
  (AOS/LOS) and, when live,
  `readiness`. Groups are keyed by their first target; `targets` lists every target.
  """

  alias Cadence.Commanding.CommandEndpoints
  alias Cadence.Commanding.CommandGroupViews.Waiting
  alias Cadence.Contacts.UplinkPasses
  alias Cadence.Contacts.UplinkReadiness
  alias Cadence.Fleet.SourceEndpoints

  @doc """
  The passes each group waits for. `targets: :first` (the Commands list: its block describes the
  group's first target) reads that target only, so the cost is the page's groups, not their
  targets; `:all` (the default) lists every target's passes.
  """
  @spec for_command_groups(binary(), binary(), [binary()], keyword()) :: map()
  def for_command_groups(org, mission, group_ids, opts \\ []) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    table = Keyword.get(opts, :table, UplinkReadiness.table())

    by_group =
      Waiting.endpoints(org, mission, group_ids, targets: Keyword.get(opts, :targets, :all))

    refs = by_group |> Map.values() |> List.flatten() |> Enum.uniq()
    spacecraft = SourceEndpoints.spacecraft_ids(org, mission, refs)

    targets =
      Map.new(by_group, fn {group_id, refs} ->
        {group_id, refs |> Enum.map(&spacecraft[&1]) |> Enum.reject(&is_nil/1) |> Enum.uniq()}
      end)

    ids = targets |> Map.values() |> List.flatten() |> Enum.uniq()
    live = live_by_spacecraft(org, mission, table)
    upcoming = UplinkPasses.upcoming(org, mission, ids, now, 2)

    Map.new(targets, fn {group_id, spacecraft_ids} ->
      per_target = Enum.map(spacecraft_ids, &target(&1, live, upcoming))
      first = List.first(per_target) || %{contact: nil, next_contact: nil}
      {group_id, %{contact: first.contact, next_contact: first.next_contact, targets: per_target}}
    end)
  end

  @doc """
  How many groups with commands still queued on one spacecraft's lanes wait on each of its
  passes: `%{scheduled_contact_id => count}` (R107, QA-8001). A group on the spacecraft's lanes
  waits on that spacecraft's live pass, else its next commandable one, so this is the spacecraft's
  own target only: the groups' other targets and members are not read, and no progress.
  """
  @spec queued_on_spacecraft(binary(), binary(), binary(), keyword()) :: %{
          binary() => pos_integer()
        }
  def queued_on_spacecraft(org, mission, spacecraft_id, opts \\ []) do
    case Waiting.queued_on(org, mission, CommandEndpoints.lanes(org, mission, spacecraft_id)) do
      [] ->
        %{}

      group_ids ->
        now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
        table = Keyword.get(opts, :table, UplinkReadiness.table())
        live = live_by_spacecraft(org, mission, table)
        upcoming = UplinkPasses.upcoming(org, mission, [spacecraft_id], now, 2)

        case target(spacecraft_id, live, upcoming) do
          %{contact: %{scheduled_contact_id: id}} -> %{id => length(group_ids)}
          %{next_contact: %{scheduled_contact_id: id}} -> %{id => length(group_ids)}
          _none -> %{}
        end
    end
  end

  defp target(spacecraft_id, live, upcoming) do
    current = live[spacecraft_id]
    passes = Map.get(upcoming, spacecraft_id, [])

    next =
      passes
      |> Enum.reject(&(current && &1.scheduled_contact_id == current.scheduled_contact_id))
      |> List.first()

    %{
      spacecraft_id: spacecraft_id,
      contact: current && pass(current, UplinkReadiness.view(current)),
      next_contact: next && pass(next, nil)
    }
  end

  defp pass(pass, readiness),
    do: %{
      scheduled_contact_id: pass.scheduled_contact_id,
      ground_station_ref: pass.ground_station_ref,
      starts_at: pass.starts_at,
      ends_at: pass.ends_at,
      readiness: readiness
    }

  defp live_by_spacecraft(org, mission, table) do
    org
    |> UplinkReadiness.live(mission, table)
    |> Enum.sort_by(& &1.starts_at, DateTime)
    |> Map.new(&{&1.spacecraft_id, &1})
  end

  @doc false
  def spacecraft_by_endpoint(org, mission) do
    org
    |> SourceEndpoints.list_source_endpoints(mission)
    |> Map.new(&{&1.source_endpoint_id, &1.spacecraft_id})
  end
end
