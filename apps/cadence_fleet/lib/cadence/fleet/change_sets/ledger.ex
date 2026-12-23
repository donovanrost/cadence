defmodule Cadence.Fleet.ChangeSets.Ledger do
  @moduledoc """
  The mission configuration revision ledger: the head pointer, revisions and their entries.

  A mission's ledger starts with a `baseline` revision `r1` ("configuration as of the start of the
  ledger") the first time it is touched. There are no entries before r1, so nothing can be
  compared with or rolled back past it.
  """

  import Ecto.Query

  alias Cadence.Boundary.Ids
  alias Cadence.Fleet.ChangeSets.Contracts.Document
  alias Cadence.Fleet.ChangeSets.{HeadRow, RevisionEntryRow, RevisionRow}
  alias Cadence.Platform.Repo

  @baseline_summary "Configuration as of the start of the revision ledger"

  @doc "Returns the head, creating the r1 baseline if the mission has no ledger yet."
  @spec ensure_head(String.t(), String.t()) :: HeadRow.t()
  def ensure_head(organization_id, mission_id) do
    case Repo.get(HeadRow, mission_id) do
      %HeadRow{} = head -> head
      nil -> create_baseline(organization_id, mission_id)
    end
  end

  @doc "Locks the head row for an apply. Must run inside a transaction."
  @spec lock_head(String.t(), String.t()) :: HeadRow.t()
  def lock_head(organization_id, mission_id) do
    ensure_head(organization_id, mission_id)

    HeadRow
    |> where([head], head.mission_id == ^mission_id)
    |> lock("FOR UPDATE")
    |> Repo.one!()
  end

  @doc """
  Writes revision `head + 1` with its entries and moves the head. Must run inside a transaction
  holding `lock_head/2`.
  """
  @spec record(HeadRow.t(), map(), [map()]) :: {:ok, RevisionRow.t()} | {:error, term()}
  def record(%HeadRow{} = head, attrs, entries) do
    number = head.revision_number + 1
    # #261: a caller may choose the id before its transaction, to prove the revision is its own
    # if the connection drops.
    revision_id = Map.get(attrs, :revision_id) || Ids.new("config_revision")

    revision = %RevisionRow{
      revision_id: revision_id,
      organization_id: head.organization_id,
      mission_id: head.mission_id,
      revision_number: number,
      kind: Map.fetch!(attrs, :kind),
      change_set_id: Map.get(attrs, :change_set_id),
      rolls_back_to: Map.get(attrs, :rolls_back_to),
      applied_by: Map.fetch!(attrs, :applied_by),
      submitted_by: Map.fetch!(attrs, :submitted_by),
      applied_at: Map.fetch!(attrs, :applied_at),
      reason: Map.fetch!(attrs, :reason),
      approvals: Map.get(attrs, :approvals, []),
      summary: Map.fetch!(attrs, :summary),
      entry_count: length(entries),
      activation_id: Map.get(attrs, :activation_id),
      generation: Map.get(attrs, :generation),
      content_sha256: Map.get(attrs, :content_sha256)
    }

    with {:ok, revision} <- Repo.insert(revision),
         {_count, nil} <- insert_entries(revision, entries),
         {1, nil} <- move_head(head, revision) do
      {:ok, revision}
    end
  end

  @spec fetch_revision(String.t(), pos_integer()) :: {:ok, RevisionRow.t()} | {:error, term()}
  def fetch_revision(mission_id, number) do
    case Repo.get_by(RevisionRow, mission_id: mission_id, revision_number: number) do
      nil -> {:error, :revision_not_found}
      revision -> {:ok, revision}
    end
  end

  @spec list_revisions(String.t(), keyword()) :: [RevisionRow.t()]
  def list_revisions(mission_id, opts \\ []) do
    limit = opts |> Keyword.get(:limit, 25) |> min(200)
    before = Keyword.get(opts, :before)

    RevisionRow
    |> where([revision], revision.mission_id == ^mission_id)
    |> maybe_before(before)
    |> order_by([revision], desc: revision.revision_number)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc """
  The applied revisions of all of `mission_ids` (applied at or after `since`; all for nil), newest
  first within each mission, in one statement.
  """
  @spec applied_revisions(String.t(), [String.t()], DateTime.t() | nil) :: [RevisionRow.t()]
  def applied_revisions(organization_id, mission_ids, since) do
    RevisionRow
    |> where(
      [revision],
      revision.organization_id == ^organization_id and revision.mission_id in ^mission_ids and
        not is_nil(revision.applied_at)
    )
    |> applied_since(since)
    |> order_by([revision], asc: revision.mission_id, desc: revision.revision_number)
    |> Repo.all()
  end

  defp applied_since(query, nil), do: query
  defp applied_since(query, since), do: where(query, [revision], revision.applied_at >= ^since)

  @doc """
  One page of a revision's entries, by `position`: up to `limit` rows after position `after`
  (nil: from the start), and the position to continue from (nil on the last page).
  """
  @spec entries_page(String.t(), integer() | nil, pos_integer()) ::
          {[RevisionEntryRow.t()], integer() | nil}
  def entries_page(revision_id, after_position, limit) do
    rows =
      RevisionEntryRow
      |> where([entry], entry.revision_id == ^revision_id)
      |> after_position(after_position)
      |> order_by([entry], asc: entry.position)
      |> limit(^(limit + 1))
      |> Repo.all()

    case Enum.split(rows, limit) do
      {page, []} -> {page, nil}
      {page, _more} -> {page, List.last(page).position}
    end
  end

  defp after_position(query, nil), do: query
  defp after_position(query, position), do: where(query, [entry], entry.position > ^position)

  @doc "How many entries a revision holds."
  @spec entry_count(String.t()) :: non_neg_integer()
  def entry_count(revision_id) do
    RevisionEntryRow
    |> where([entry], entry.revision_id == ^revision_id)
    |> Repo.aggregate(:count)
  end

  @doc "The kinds a revision's entries touch."
  @spec kinds(String.t()) :: [String.t()]
  def kinds(revision_id) do
    RevisionEntryRow
    |> where([entry], entry.revision_id == ^revision_id)
    |> select([entry], entry.kind)
    |> distinct(true)
    |> Repo.all()
  end

  @doc """
  The entities changed between revisions `from` (exclusive) and `to`, one row per entity ordered
  by `(kind, entity_id)`: the revisions that touched it, its first `before` and its last `after`
  (the intermediate documents stay in the database). An entity whose two ends are the same
  document is left out. `after_key` is the `{kind, entity_id}` to continue after; the second
  element is the key to continue from, nil on the last page.
  """
  @spec compare_page(
          String.t(),
          integer(),
          integer(),
          {String.t(), String.t()} | nil,
          pos_integer()
        ) ::
          {[map()], {String.t(), String.t()} | nil}
  def compare_page(mission_id, from, to, after_key, limit) do
    rows =
      from(group in subquery(range_groups(mission_id, from, to, after_key)),
        where:
          fragment(
            "NOT (? IS NOT NULL AND ? IS NOT NULL AND ? = ?)",
            group.first_before,
            group.last_after,
            group.first_before,
            group.last_after
          ),
        order_by: [asc: group.kind, asc: group.entity_id],
        limit: ^(limit + 1)
      )
      |> Repo.all()

    case Enum.split(rows, limit) do
      {page, []} -> {page, nil}
      {page, _more} -> {page, key_of(List.last(page))}
    end
  end

  @doc "How many entities `compare_page/5` pages over."
  @spec compare_count(String.t(), integer(), integer()) :: non_neg_integer()
  def compare_count(mission_id, from, to) do
    from(group in subquery(range_groups(mission_id, from, to, nil)),
      where:
        fragment(
          "NOT (? IS NOT NULL AND ? IS NOT NULL AND ? = ?)",
          group.first_before,
          group.last_after,
          group.first_before,
          group.last_after
        )
    )
    |> Repo.aggregate(:count)
  end

  defp key_of(%{kind: kind, entity_id: entity_id}), do: {kind, entity_id}

  defp range_groups(mission_id, from, to, after_key) do
    RevisionEntryRow
    |> where(
      [entry],
      entry.mission_id == ^mission_id and entry.revision_number > ^from and
        entry.revision_number <= ^to
    )
    |> after_key(after_key)
    |> group_by([entry], [entry.kind, entry.entity_id])
    |> order_by([entry], asc: entry.kind, asc: entry.entity_id)
    |> select([entry], %{
      kind: entry.kind,
      entity_id: entry.entity_id,
      revisions:
        fragment(
          "array_agg(DISTINCT ? ORDER BY ?)",
          entry.revision_number,
          entry.revision_number
        ),
      first_before:
        fragment(
          "(array_agg(? ORDER BY ?, ?))[1]",
          entry.before,
          entry.revision_number,
          entry.position
        ),
      last_after:
        fragment(
          "(array_agg(? ORDER BY ? DESC, ? DESC))[1]",
          entry.after,
          entry.revision_number,
          entry.position
        )
    })
  end

  defp after_key(query, nil), do: query

  defp after_key(query, {kind, entity_id}) do
    where(
      query,
      [entry],
      fragment("(?, ?) > (?, ?)", entry.kind, entry.entity_id, ^kind, ^entity_id)
    )
  end

  @doc "How many entries revisions `from < n <= to` hold: one aggregate over their `entry_count`."
  @spec entry_count_between(String.t(), integer(), integer()) :: non_neg_integer()
  def entry_count_between(mission_id, from, to) do
    RevisionRow
    |> where(
      [revision],
      revision.mission_id == ^mission_id and revision.revision_number > ^from and
        revision.revision_number <= ^to
    )
    |> select([revision], coalesce(sum(revision.entry_count), 0))
    |> Repo.one()
    |> Kernel.||(0)
  end

  @doc "Entries with `from < revision_number <= to`, oldest first."
  @spec entries_between(String.t(), integer(), integer()) :: [RevisionEntryRow.t()]
  def entries_between(mission_id, from, to) do
    RevisionEntryRow
    |> where(
      [entry],
      entry.mission_id == ^mission_id and entry.revision_number > ^from and
        entry.revision_number <= ^to
    )
    |> order_by([entry], asc: entry.revision_number, asc: entry.position)
    |> Repo.all()
  end

  @doc """
  The newest revision numbers (below `before`, when given) that touch any of `kinds` of one
  entity: up to `limit`, and whether more follow.
  """
  @spec entity_revision_numbers(
          String.t(),
          [String.t()],
          String.t(),
          integer() | nil,
          pos_integer()
        ) ::
          {[integer()], boolean()}
  def entity_revision_numbers(mission_id, kinds, entity_id, before, limit) do
    numbers =
      RevisionEntryRow
      |> where(
        [entry],
        entry.mission_id == ^mission_id and entry.kind in ^kinds and entry.entity_id == ^entity_id
      )
      |> before_number(before)
      |> select([entry], entry.revision_number)
      |> distinct(true)
      |> order_by([entry], desc: entry.revision_number)
      |> limit(^(limit + 1))
      |> Repo.all()

    {Enum.take(numbers, limit), length(numbers) > limit}
  end

  defp before_number(query, nil), do: query
  defp before_number(query, before), do: where(query, [entry], entry.revision_number < ^before)

  @doc "One entity's entries (of `kinds`) in the given revisions, oldest first."
  @spec entity_entries_in(String.t(), [String.t()], String.t(), [integer()]) ::
          [RevisionEntryRow.t()]
  def entity_entries_in(_mission_id, _kinds, _entity_id, []), do: []

  def entity_entries_in(mission_id, kinds, entity_id, numbers) do
    RevisionEntryRow
    |> where(
      [entry],
      entry.mission_id == ^mission_id and entry.kind in ^kinds and entry.entity_id == ^entity_id and
        entry.revision_number in ^numbers
    )
    |> order_by([entry], asc: entry.revision_number, asc: entry.position)
    |> Repo.all()
  end

  @doc "The revisions with these numbers: `number => row`."
  @spec revisions_by_numbers(String.t(), [integer()]) :: %{integer() => RevisionRow.t()}
  def revisions_by_numbers(_mission_id, []), do: %{}

  def revisions_by_numbers(mission_id, numbers) do
    RevisionRow
    |> where(
      [revision],
      revision.mission_id == ^mission_id and revision.revision_number in ^numbers
    )
    |> Repo.all()
    |> Map.new(&{&1.revision_number, &1})
  end

  @spec entity_entries(String.t(), String.t(), String.t()) :: [RevisionEntryRow.t()]
  def entity_entries(mission_id, kind, entity_id) do
    RevisionEntryRow
    |> where(
      [entry],
      entry.mission_id == ^mission_id and entry.kind == ^kind and entry.entity_id == ^entity_id
    )
    |> order_by([entry], desc: entry.revision_number, desc: entry.position)
    |> Repo.all()
  end

  @doc """
  `entity_entries/3` for several entities in one statement: `entity_id => entries`, each list
  newest first; an entity with no entry is absent.
  """
  @spec entity_entries_many(String.t(), String.t(), [String.t()]) :: %{
          String.t() => [RevisionEntryRow.t()]
        }
  def entity_entries_many(_mission_id, _kind, []), do: %{}

  def entity_entries_many(mission_id, kind, entity_ids) do
    RevisionEntryRow
    |> where(
      [entry],
      entry.mission_id == ^mission_id and entry.kind == ^kind and entry.entity_id in ^entity_ids
    )
    |> order_by([entry], desc: entry.revision_number, desc: entry.position)
    |> Repo.all()
    |> Enum.group_by(& &1.entity_id)
  end

  defp create_baseline(organization_id, mission_id) do
    revision_id = "config_revision_baseline:" <> mission_id
    now = DateTime.utc_now()

    Repo.insert(
      %RevisionRow{
        revision_id: revision_id,
        organization_id: organization_id,
        mission_id: mission_id,
        revision_number: 1,
        kind: "baseline",
        applied_by: %{"kind" => "system", "id" => "cadence", "name" => "Cadence"},
        submitted_by: %{"kind" => "system", "id" => "cadence", "name" => "Cadence"},
        applied_at: now,
        reason: @baseline_summary,
        summary: @baseline_summary
      },
      # Two first requests race here; the baseline id is deterministic, so any conflict (primary
      # key or revision number) means the other one already wrote it.
      on_conflict: :nothing
    )

    Repo.insert(
      %HeadRow{
        mission_id: mission_id,
        organization_id: organization_id,
        revision_number: 1,
        revision_id: revision_id
      },
      on_conflict: :nothing,
      conflict_target: [:mission_id]
    )

    Repo.get!(HeadRow, mission_id)
  end

  defp insert_entries(_revision, []), do: {0, nil}

  defp insert_entries(revision, entries) do
    rows =
      entries
      |> Enum.with_index()
      |> Enum.map(fn {entry, index} ->
        %{
          entry_id: Ids.new("config_entry"),
          revision_id: revision.revision_id,
          organization_id: revision.organization_id,
          mission_id: revision.mission_id,
          revision_number: revision.revision_number,
          position: index,
          kind: entry.kind,
          entity_id: entry.entity_id,
          op: Atom.to_string(entry.op),
          before: entry.previous,
          after: entry.proposed,
          paths: Document.changed_paths(entry.previous, entry.proposed)
        }
      end)

    rows
    # A 1,000-craft rollout also records the profile edit. Keep that ledger write in one
    # batch, with room below PostgreSQL's parameter limit for all 12 entry fields.
    |> Enum.chunk_every(1_500)
    |> Enum.reduce({0, nil}, fn chunk, {count, nil} ->
      {inserted, nil} = Repo.insert_all(RevisionEntryRow, chunk)
      {count + inserted, nil}
    end)
  end

  defp move_head(head, revision) do
    HeadRow
    |> where([row], row.mission_id == ^head.mission_id)
    |> Repo.update_all(
      set: [
        revision_number: revision.revision_number,
        revision_id: revision.revision_id,
        updated_at: DateTime.utc_now()
      ]
    )
  end

  defp maybe_before(query, nil), do: query

  defp maybe_before(query, number) when is_integer(number),
    do: where(query, [revision], revision.revision_number < ^number)
end
