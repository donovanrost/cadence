defmodule CadenceWeb.Console.Fleet.FleetJSON do
  @moduledoc "Wire shape of the console fleet read. Contract: docs/apogee/api/ops.md."

  alias CadenceWeb.Console.WireValue

  @doc """
  One page of `GET /fleet`: the envelope of the whole mission (counts, commands, limits, planes)
  and the `page_rows` of the worst-first page, with `matched`, the rows the filters keep, and
  `matched_counts`, the state counts of those rows (R66). Contacts not tracked leaves its
  `in_contact` null, as the envelope's does.
  """
  @spec page(map(), map(), boolean(), [map()], non_neg_integer(), map()) :: map()
  def page(fleet, commands, limits_configured?, page_rows, matched, matched_counts) do
    fleet
    |> envelope(limits_configured?)
    |> Map.merge(%{
      commands: commands,
      matched: matched,
      matched_counts: Map.put_new(matched_counts, :in_contact, nil),
      spacecraft: Enum.map(page_rows, &spacecraft/1)
    })
  end

  @doc """
  The mission's envelope without rows: what every viewer shares and `GET /fleet` and the live push
  both carry.
  """
  @spec envelope(map(), boolean()) :: map()
  def envelope(fleet, limits_configured?) do
    %{
      observed_at: fleet.observed_at,
      stale_after_s: fleet.stale_after_s,
      # "degraded": the durable history store didn't answer in time; freshness comes only from
      # live values, so a spacecraft not heard since the last restart can read never heard.
      telemetry: fleet |> Map.get(:telemetry, :ok) |> to_string(),
      last_received_at: fleet.last_received_at,
      # Not tracked yet: limit-transition history.
      counts: Map.put(fleet.counts, :critical_delta_1h, nil),
      limits: %{configured: limits_configured?},
      planes: fleet.planes
    }
  end

  @doc """
  The fleet with every row, built once per mission for the live push
  (`CadenceWeb.Console.Fleet.FleetSource`), which diffs the rows and sends only the envelope and
  layout rows (`FleetPush`). Each socket adds its own `commands`.
  """
  @spec mission(map(), boolean()) :: map()
  def mission(fleet, limits_configured?),
    do:
      fleet
      |> envelope(limits_configured?)
      |> Map.put(:spacecraft, Enum.map(fleet.spacecraft, &spacecraft/1))

  @doc """
  `GET /fleet/layout`: the compact row of every spacecraft (what the matrix and the constellation
  place and what a hover says), about a third of a full row.
  """
  @spec layout(map()) :: map()
  def layout(fleet),
    do: %{observed_at: fleet.observed_at, rows: Enum.map(fleet.spacecraft, &layout_row/1)}

  @doc "One layout row, from a fleet row (atom keys) or its wire form."
  @spec layout_row(map()) :: map()
  def layout_row(row) do
    %{
      id: row.id,
      scid: row.scid,
      name: row.name,
      plane: row.plane,
      slot: row.slot,
      phase_deg: row.phase_deg,
      state: state(row.state),
      in_contact: row.in_contact,
      # R66: what the matrix dims by (profile) and what its hover says (last heard, worst point).
      profile_id: profile_id(row.profile),
      last_received_at: whole_seconds(row.last_received_at),
      worst_point: lean_worst_point(row.worst_point)
    }
  end

  defp profile_id(nil), do: nil
  defp profile_id(%{id: id}), do: id

  defp lean_worst_point(nil), do: nil

  defp lean_worst_point(point),
    do: %{
      point_name: point.point_name,
      source: to_string(point.source),
      evaluated_at: whole_seconds(point.evaluated_at)
    }

  # A hover says "3m ago"; the microseconds are bytes on every row.
  defp whole_seconds(nil), do: nil
  defp whole_seconds(%DateTime{} = at), do: DateTime.truncate(at, :second)

  defp state(state) when is_atom(state), do: Atom.to_string(state)
  defp state(state), do: state

  @doc "One spacecraft row (also the payload unit of the planned `fleet` channel delta)."
  @spec spacecraft(map()) :: map()
  def spacecraft(row) do
    %{
      id: row.id,
      name: row.name,
      scid: row.scid,
      profile: row.profile,
      plane: row.plane,
      slot: row.slot,
      phase_deg: row.phase_deg,
      operational_phase: row.operational_phase,
      state: Atom.to_string(row.state),
      limit_state: Atom.to_string(row.limit_state),
      violating_points: row.violating_points,
      worst_point: worst_point(row.worst_point),
      last_received_at: row.last_received_at,
      stale: row.stale,
      in_contact: row.in_contact,
      next_aos_at: row.next_aos_at,
      last_los_at: row.last_los_at
    }
  end

  defp worst_point(nil), do: nil

  defp worst_point(point) do
    %{
      source: Atom.to_string(point.source),
      point_id: point.point_id,
      point_name: point.point_name,
      value: WireValue.encode(point.value),
      limit_state: Atom.to_string(point.limit_state),
      raw_limit_state: point.raw_limit_state,
      received_at: point.received_at,
      evaluated_at: point.evaluated_at
    }
  end
end
