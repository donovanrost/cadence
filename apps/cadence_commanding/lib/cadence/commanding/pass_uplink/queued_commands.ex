defmodule Cadence.Commanding.PassUplink.QueuedCommands do
  @moduledoc """
  A pass detail's `queued_commands` (U55): the pass's spacecraft's queued command requests, how many
  of them expire before its next commandable contact, and that contact (corrected windows, canceled
  and uplink-dropped contacts skipped). `nil` when the pass names no spacecraft.
  """

  alias Cadence.Commanding.GroupPasses
  alias Cadence.Commanding.Queue
  alias Cadence.Commanding.UplinkPasses
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.GroundStations.Contracts.StationRefs

  @spec queued(binary(), binary(), map(), DateTime.t()) :: map() | nil
  def queued(org, mission, pass, now) do
    spacecraft_id = pass.spacecraft && pass.spacecraft.id

    case spacecraft_id do
      nil -> nil
      id -> queued_for(org, mission, id, after_pass(pass, now))
    end
  end

  defp queued_for(org, mission, spacecraft_id, after_at) do
    refs =
      for {ref, ^spacecraft_id} <- GroupPasses.spacecraft_by_endpoint(org, mission), do: ref

    requests =
      Enum.flat_map(refs, fn ref ->
        Queue.list_command_requests(org, mission,
          source_endpoint_ref: ref,
          lifecycle_state: :queued
        )
      end)

    next =
      org
      |> UplinkPasses.upcoming(mission, [spacecraft_id], after_at, 1)
      |> Map.get(spacecraft_id, [])
      |> List.first()

    %{
      count: length(requests),
      expiring_before_next: expiring(requests, next),
      next_contact: next && next_contact(org, mission, next)
    }
  end

  defp expiring(_requests, nil), do: nil

  defp expiring(requests, %{starts_at: starts_at}) do
    case for(
           %{expires_at: %DateTime{} = at} <- requests,
           DateTime.compare(at, starts_at) == :lt,
           do: at
         ) do
      [] -> nil
      times -> %{count: length(times), earliest_at: Enum.min(times, DateTime)}
    end
  end

  defp next_contact(org, mission, next) do
    %{
      station:
        StationRefs.resolve(
          next.ground_station_ref,
          GroundStations.station_ref_index(org, mission)
        ),
      starts_at: next.starts_at
    }
  end

  defp after_pass(%{ends_at: %DateTime{} = ends_at}, now),
    do: if(DateTime.compare(ends_at, now) == :gt, do: ends_at, else: now)

  defp after_pass(_pass, now), do: now
end
