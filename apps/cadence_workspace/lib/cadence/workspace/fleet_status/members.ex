defmodule Cadence.Workspace.FleetStatus.Members do
  @moduledoc """
  The attention directory (`Cadence.Attention.Issues.Contracts.Directory`): spacecraft named for
  the operator's queue, from the facts of the craft they name (`FleetStatus.rows_for/4`), never
  from the whole roster.

    * `members/3` is the queue member of each craft: its name and SCID and the fleet's facts for it
      (plane, freshness, violating points). A craft that left the fleet (archived) is still named,
      with those facts `nil`; an id no craft has is left out.
    * `names/3` is the lighter `%{id, name, scid}` for a source's own objects, one batched read of the
      fleet directory (`Cadence.Fleet.Directory`), archived craft included.

  The attention directory stays this module, registered at `config :cadence_platform,
  :attention_directory`: `members/3` carries telemetry facts (plane, freshness, violating points)
  that the identity-only fleet directory (ADR-026 section 4) does not hold, so the directory
  serves `names/3` and this module composes the rest.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Directory

  alias Cadence.Fleet.Directory
  alias Cadence.Workspace.FleetStatus

  @doc "A queue member from a `FleetStatus` row."
  @spec member(map()) :: map()
  def member(craft) do
    %{
      id: craft.id,
      name: craft.name,
      scid: craft.scid,
      plane: craft.plane,
      stale: craft.stale,
      last_received_at: craft.last_received_at,
      violating_points: craft.violating_points
    }
  end

  @impl true
  def members(org, mission, ids) do
    in_fleet =
      org
      |> FleetStatus.rows_for(mission, ids)
      |> Map.new(&{&1.id, member(&1)})

    outside =
      org
      |> names(mission, Enum.reject(ids, &Map.has_key?(in_fleet, &1)))
      |> Map.new(fn {id, craft} ->
        {id,
         member(%{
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

  @impl true
  def names(_org, _mission, []), do: %{}

  def names(org, mission, ids) do
    case Directory.spacecraft_by_ids(org, mission, ids) do
      {:ok, found} ->
        Map.new(found, fn {id, craft} ->
          {id, %{id: id, name: craft.display_name, scid: craft.scid}}
        end)

      {:error, _reason} ->
        %{}
    end
  end
end
