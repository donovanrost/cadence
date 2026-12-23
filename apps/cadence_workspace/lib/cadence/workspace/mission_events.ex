defmodule Cadence.Workspace.MissionEvents do
  @moduledoc """
  Mission-scoped timeline reads over the `mission_events` projection.
  """

  import Ecto.Query

  alias Cadence.Contribution.MissionEvents.Entry
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.Repo
  alias Cadence.Workspace.MissionEvents.MissionEventRow

  @spec fetch_for_mission(binary(), binary(), binary()) ::
          {:ok, Entry.t()} | {:error, :mission_event_not_found}
  def fetch_for_mission(organization_id, mission_id, mission_event_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(mission_event_id) do
    MissionEventRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.mission_event_id == ^mission_event_id
    )
    |> Repo.one()
    |> case do
      %MissionEventRow{} = row ->
        {:ok, MissionEventRow.to_domain(row, OperationalEvents.registered_kinds())}

      nil ->
        {:error, :mission_event_not_found}
    end
  end

  @doc "Fetches canonical overrides for a bounded set of candidate event identities."
  def fetch_many_for_mission(organization_id, mission_id, ids) when is_list(ids) do
    ids
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      MissionEventRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.mission_event_id in ^chunk
      )
      |> Repo.all()
      |> domain_entries()
    end)
  end

  @spec list_for_mission(binary(), keyword()) :: [Entry.t()]
  def list_for_mission(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    limit = Keyword.get(opts, :limit, 100)
    cursor = Keyword.get(opts, :cursor)

    MissionEventRow
    |> where([row], row.mission_id == ^mission_id)
    |> maybe_apply_cursor(cursor)
    |> maybe_filter_time_range(opts)
    |> maybe_filter_atoms(:category, Keyword.get(opts, :category))
    |> maybe_filter_atoms(:kind, Keyword.get(opts, :kind))
    |> maybe_exclude_housekeeping(Keyword.get(opts, :exclude_housekeeping))
    |> maybe_filter_atoms(:severity, Keyword.get(opts, :severity))
    |> maybe_filter_equals(:spacecraft_id, Keyword.get(opts, :spacecraft_id))
    |> maybe_filter_equals(:source_endpoint_ref, Keyword.get(opts, :source_endpoint_ref))
    |> maybe_filter_equals(:scheduled_contact_id, Keyword.get(opts, :scheduled_contact_id))
    |> maybe_filter_equals(:realized_contact_id, Keyword.get(opts, :realized_contact_id))
    |> maybe_filter_equals(:path_id, Keyword.get(opts, :path_id))
    |> maybe_filter_equals(:capability_instance_id, Keyword.get(opts, :capability_instance_id))
    |> order_by_direction(Keyword.get(opts, :order, :desc))
    |> limit(^limit)
    |> Repo.all()
    |> domain_entries()
  end

  @spec list_for_mission(binary(), binary(), keyword()) :: [Entry.t()]
  def list_for_mission(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    limit = Keyword.get(opts, :limit, 100)
    cursor = Keyword.get(opts, :cursor)

    MissionEventRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> maybe_apply_cursor(cursor)
    |> maybe_filter_time_range(opts)
    |> maybe_filter_atoms(:category, Keyword.get(opts, :category))
    |> maybe_filter_atoms(:kind, Keyword.get(opts, :kind))
    |> maybe_exclude_housekeeping(Keyword.get(opts, :exclude_housekeeping))
    |> maybe_filter_atoms(:severity, Keyword.get(opts, :severity))
    |> maybe_where(Keyword.get(opts, :where))
    |> maybe_filter_equals(:spacecraft_id, Keyword.get(opts, :spacecraft_id))
    |> maybe_filter_equals(:source_endpoint_ref, Keyword.get(opts, :source_endpoint_ref))
    |> maybe_filter_equals(:scheduled_contact_id, Keyword.get(opts, :scheduled_contact_id))
    |> maybe_filter_equals(:realized_contact_id, Keyword.get(opts, :realized_contact_id))
    |> maybe_filter_equals(:path_id, Keyword.get(opts, :path_id))
    |> maybe_filter_equals(:capability_instance_id, Keyword.get(opts, :capability_instance_id))
    |> order_by_direction(Keyword.get(opts, :order, :desc))
    |> limit(^limit)
    |> Repo.all()
    |> domain_entries()
  end

  defp maybe_where(query, nil), do: query
  defp maybe_where(query, predicate), do: where(query, ^predicate)

  defp maybe_apply_cursor(query, %{
         occurred_at: %DateTime{} = occurred_at,
         mission_event_id: event_id
       })
       when is_binary(event_id) do
    where(
      query,
      [row],
      row.occurred_at < ^occurred_at or
        (row.occurred_at == ^occurred_at and
           fragment("? COLLATE \"C\"", row.mission_event_id) < ^event_id)
    )
  end

  defp maybe_apply_cursor(query, %{occurred_at: %DateTime{} = occurred_at}) do
    where(query, [row], row.occurred_at < ^occurred_at)
  end

  defp maybe_apply_cursor(query, _cursor), do: query

  defp maybe_filter_time_range(query, opts) do
    query
    |> maybe_filter_from_occurred_at(Keyword.get(opts, :from_occurred_at))
    |> maybe_filter_to_occurred_at(Keyword.get(opts, :to_occurred_at))
  end

  defp maybe_filter_from_occurred_at(query, %DateTime{} = from) do
    where(query, [row], row.occurred_at >= ^from)
  end

  defp maybe_filter_from_occurred_at(query, _from), do: query

  defp maybe_filter_to_occurred_at(query, %DateTime{} = to) do
    where(query, [row], row.occurred_at < ^to)
  end

  defp maybe_filter_to_occurred_at(query, _to), do: query

  # The Timeline's housekeeping rows (`source_*` and `*watermark*` kinds, the console's `data`
  # kind): skipped in SQL when the reader excludes them (`exclude_housekeeping: true`), so a
  # default page doesn't read ~92% of rows (per-write watermarks) only to drop them.
  defp maybe_exclude_housekeeping(query, true),
    do:
      where(
        query,
        [row],
        not like(row.kind, "source\\_%") and not like(row.kind, "%watermark%")
      )

  defp maybe_exclude_housekeeping(query, _keep), do: query

  @doc """
  The SQL `LIKE` patterns of the timeline's housekeeping kinds (`source_*` and `*watermark*`), for a
  reader that excludes them from another table (`exclude_kinds_like:` of the operational event store).
  """
  @spec housekeeping_kind_patterns() :: [binary()]
  def housekeeping_kind_patterns, do: ["source\\_%", "%watermark%"]

  defp domain_entries(rows) do
    known_kinds = OperationalEvents.registered_kinds()
    Enum.map(rows, &MissionEventRow.to_domain(&1, known_kinds))
  end

  defp maybe_filter_atoms(query, _field, nil), do: query

  defp maybe_filter_atoms(query, field, values) do
    normalized_values =
      values
      |> List.wrap()
      |> Enum.map(&normalize_filter_value/1)

    where(query, [row], field(row, ^field) in ^normalized_values)
  end

  defp maybe_filter_equals(query, _field, nil), do: query

  defp maybe_filter_equals(query, field, value) when is_binary(value) do
    where(query, [row], field(row, ^field) == ^value)
  end

  defp order_by_direction(query, :asc) do
    order_by(query, [row],
      asc: row.occurred_at,
      asc: fragment("? COLLATE \"C\"", row.mission_event_id)
    )
  end

  defp order_by_direction(query, "asc"), do: order_by_direction(query, :asc)

  defp order_by_direction(query, _order) do
    order_by(query, [row],
      desc: row.occurred_at,
      desc: fragment("? COLLATE \"C\"", row.mission_event_id)
    )
  end

  defp normalize_filter_value(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize_filter_value(value) when is_binary(value), do: value
end
