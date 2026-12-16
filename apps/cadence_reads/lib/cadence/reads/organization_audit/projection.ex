defmodule Cadence.Reads.OrganizationAudit.Projection do
  @moduledoc """
  The organization audit's Workspace-owned table (`reads.organization_audit_entries`).

  `rebuild/1` runs `OrganizationAudit.Sources` for one organization and replaces its entries in one
  transaction, each event keeping its position in the merge (`ordinal`) so ties order as the merge
  did. `page/2` is the screen's one statement: window, actor, kinds and mission filters, order and
  paging all happen in SQL. `ensure_fresh/1` is the backfill and the staleness bound: an
  organization with no build row is built by its first read, and entries older than
  `config :cadence_reads, :organization_audit_ttl_ms` are built again, so a record no area
  publishes for yet still reaches the log within that bound (0 builds on every read).
  """

  import Ecto.Query

  alias Cadence.Platform.Repo
  alias Cadence.Reads.OrganizationAudit.{BuildRow, EntryRow, Sources}

  @default_ttl_ms 5_000
  @chunk 1_000
  @keys ~w(kind id name label)a
  @fields ~w(id at actor kind action target mission reason)a

  @doc "Builds the organization's entries when it has none yet or they are older than the bound."
  @spec ensure_fresh(binary()) :: :ok
  def ensure_fresh(organization_id) do
    built_at =
      Repo.one(
        from(b in BuildRow, where: b.organization_id == ^organization_id, select: b.built_at)
      )

    if built_at && DateTime.diff(DateTime.utc_now(), built_at, :millisecond) < ttl_ms(),
      do: :ok,
      else: rebuild(organization_id)
  end

  @doc "Replaces the organization's entries with what its sources hold now."
  @spec rebuild(binary()) :: :ok
  def rebuild(organization_id) do
    built_at = DateTime.utc_now()

    rows =
      organization_id
      |> Sources.collect(%{})
      |> Enum.with_index()
      |> Enum.map(fn {{scope_mission_id, event}, ordinal} ->
        row(organization_id, scope_mission_id, event, ordinal)
      end)

    {:ok, :ok} =
      Repo.transaction(fn ->
        Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [
          "organization_audit:" <> organization_id
        ])

        Repo.delete_all(from(e in EntryRow, where: e.organization_id == ^organization_id))

        rows
        |> Enum.chunk_every(@chunk)
        |> Enum.each(&Repo.insert_all(EntryRow, &1))

        Repo.insert_all(BuildRow, [%{organization_id: organization_id, built_at: built_at}],
          on_conflict: [set: [built_at: built_at]],
          conflict_target: :organization_id
        )

        :ok
      end)

    :ok
  end

  @doc """
  One page, newest first (`{events, more?}`), as unnamed events. A mission-scoped event carries
  `mission_live?: true`: its mission's name is the organization's current one, read by the caller.
  """
  @spec page(binary(), map()) :: {[map()], boolean()}
  def page(organization_id, opts) do
    rows =
      from(e in EntryRow,
        where: e.organization_id == ^organization_id,
        order_by: [desc: e.at, asc: e.ordinal],
        offset: ^opts.offset,
        limit: ^(opts.limit + 1)
      )
      |> filter(opts)
      |> Repo.all()

    {page, rest} = Enum.split(rows, opts.limit)
    {Enum.map(page, &event/1), rest != []}
  end

  defp filter(query, opts) do
    query
    |> where_mission(opts[:mission_id])
    |> where_from(opts[:from])
    |> where_to(opts[:to])
    |> where_actor(opts[:actor_id])
    |> where_kinds(opts[:kinds])
  end

  defp where_mission(query, nil), do: query

  defp where_mission(query, id),
    do: where(query, [e], is_nil(e.scope_mission_id) or e.scope_mission_id == ^id)

  defp where_from(query, nil), do: query
  defp where_from(query, from), do: where(query, [e], e.at >= ^from)

  defp where_to(query, nil), do: query
  defp where_to(query, to), do: where(query, [e], e.at < ^to)

  defp where_actor(query, nil), do: query

  defp where_actor(query, actor_id),
    do: where(query, [e], fragment("?->>'id'", e.actor) == ^actor_id)

  defp where_kinds(query, kinds) when kinds in [nil, []], do: query
  defp where_kinds(query, kinds), do: where(query, [e], e.kind in ^kinds)

  defp row(organization_id, scope_mission_id, event, ordinal) do
    %{
      organization_id: organization_id,
      ordinal: ordinal,
      entry_id: event.id,
      at: event.at,
      kind: event.kind,
      action: event.action,
      reason: event.reason,
      actor: json(event.actor),
      target: json(event.target),
      mission: json(event.mission),
      extra: extra(event),
      scope_mission_id: scope_mission_id
    }
  end

  defp event(row) do
    %{
      id: row.entry_id,
      at: row.at,
      actor: atomize(row.actor),
      kind: row.kind,
      action: row.action,
      target: atomize(row.target),
      mission: atomize(row.mission),
      reason: row.reason,
      mission_live?: row.scope_mission_id != nil
    }
    |> Map.merge(unextra(row.extra))
  end

  # What an event carries beyond the common fields (a platform event's organization, an approval
  # setting's raw before and after) is kept as it was, so the page is the one the merge made.
  defp extra(event) do
    case Map.drop(event, @fields) do
      empty when map_size(empty) == 0 -> nil
      extra -> :erlang.term_to_binary(extra)
    end
  end

  defp unextra(nil), do: %{}
  defp unextra(binary), do: :erlang.binary_to_term(binary)

  defp json(nil), do: nil
  defp json(map), do: Map.new(map, fn {key, value} -> {to_string(key), value} end)

  defp atomize(nil), do: nil
  defp atomize(map), do: Map.new(map, fn {key, value} -> {atom(key), value} end)

  defp atom(key),
    do: Enum.find(@keys, &(Atom.to_string(&1) == key)) || String.to_existing_atom(key)

  defp ttl_ms,
    do: Application.get_env(:cadence_reads, :organization_audit_ttl_ms, @default_ttl_ms)
end
