defmodule Cadence.Fleet.ChangeSets.Status do
  @moduledoc """
  Read models for change sets and revisions: the head and staged bar (`current/2`), the revision
  list and detail, compare, and per-entity history. Returns plain maps; times are `DateTime`,
  revision numbers integers, actors `%{kind, id, name}`.
  """

  alias Cadence.Fleet.ChangeSets.{ActorNames, ChangeSetStore, Ledger, Limits}
  alias Cadence.Fleet.ChangeSets.Contracts.Document

  @in_review_limit 20

  @doc """
  The head and `lane`'s staged bar (ADR-020 P3, #451; U108). `change_set` is the lane's active
  set: configuration's open or in-review set, or monitoring's open set. A monitoring read also
  carries `in_review`, a summary of at most #{@in_review_limit} of its sets in review (oldest
  first; each is read in full by id), and `in_review_count`. Both lanes share the head: revisions
  from both are one sequence. A fixed number of queries however many sets are in review.
  """
  @spec current(String.t(), String.t(), String.t()) :: map()
  def current(organization_id, mission_id, lane \\ "configuration") do
    head = Ledger.ensure_head(organization_id, mission_id)
    {:ok, revision} = Ledger.fetch_revision(mission_id, head.revision_number)

    %{
      head: revision_view(revision, head.revision_number),
      lane: lane,
      change_set: mission_id |> ChangeSetStore.active(lane) |> change_set_view()
    }
    |> put_in_review(mission_id, lane)
    |> ActorNames.named(mission_id)
  end

  @doc """
  The mission's active configuration set as the queue's stale check reads it: the set's own
  fields, `staged_count`, `oldest_staged_at` and `authors` (named), with no changes and no ops,
  or nil. Two statements for the staged changes however many there are.
  """
  @spec staging_summary(String.t()) :: map() | nil
  def staging_summary(mission_id) do
    case ChangeSetStore.active(mission_id, "configuration") do
      nil ->
        nil

      set ->
        staged = ChangeSetStore.staged_summary(set.change_set_id)

        %{
          id: set.change_set_id,
          state: known(set.state),
          base_revision: set.base_revision_number,
          opened_at: set.opened_at,
          submitted_at: set.submitted_at,
          staged_count: staged.count,
          oldest_staged_at: staged.oldest_staged_at,
          authors: Enum.map(staged.authors, &actor/1)
        }
        |> ActorNames.named(mission_id)
    end
  end

  defp put_in_review(view, mission_id, "monitoring") do
    {sets, total} = ChangeSetStore.in_review(mission_id, "monitoring", @in_review_limit)
    counts = sets |> Enum.map(& &1.change_set_id) |> ChangeSetStore.staged_counts()

    Map.merge(view, %{
      in_review: Enum.map(sets, &in_review_view(&1, Map.get(counts, &1.change_set_id, 0))),
      in_review_count: total
    })
  end

  defp put_in_review(view, _mission_id, _lane), do: view

  # A set in review on the monitoring bar: who, when, why and how much, never its changes (read the
  # set by id for those).
  defp in_review_view(set, staged_count) do
    %{
      id: set.change_set_id,
      state: known(set.state),
      opened_at: set.opened_at,
      opened_by: actor(set.opened_by),
      submitted_at: set.submitted_at,
      submitted_by: actor(set.submitted_by),
      reason: set.reason,
      staged_count: staged_count
    }
  end

  @spec change_set(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def change_set(mission_id, change_set_id) do
    with {:ok, set} <- ChangeSetStore.fetch(mission_id, change_set_id),
         do: {:ok, set |> change_set_view() |> ActorNames.named(mission_id)}
  end

  @spec list_revisions(String.t(), String.t(), keyword()) :: [map()]
  def list_revisions(organization_id, mission_id, opts \\ []) do
    head = Ledger.ensure_head(organization_id, mission_id)

    mission_id
    |> Ledger.list_revisions(opts)
    |> Enum.map(&revision_view(&1, head.revision_number))
    |> ActorNames.named(mission_id)
  end

  @doc """
  The applied revisions of every mission in `mission_ids` at or after `since`, in one read: the
  list's revision maps plus `mission_id`, newest first within a mission (the organization audit).
  A mission without a ledger yet has none (a read does not create its baseline).
  """
  @spec applied_revisions(String.t(), [String.t()], DateTime.t() | nil) :: [map()]
  def applied_revisions(organization_id, mission_ids, since) do
    organization_id
    |> Ledger.applied_revisions(mission_ids, since)
    |> Enum.map(&Map.put(revision_view(&1, nil), :mission_id, &1.mission_id))
    |> ActorNames.named_in(organization_id)
  end

  @entry_page 50

  @doc """
  One revision with a page of its entries: `entries` (by position, up to `opts[:limit]`, default
  #{@entry_page}, after position `opts[:after]`), `entry_total` and `next_after` (nil on the last
  page).
  """
  @spec get_revision(String.t(), String.t(), pos_integer(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def get_revision(organization_id, mission_id, number, opts \\ []) do
    head = Ledger.ensure_head(organization_id, mission_id)

    with {:ok, revision} <- Ledger.fetch_revision(mission_id, number) do
      {rows, next_after} =
        Ledger.entries_page(
          revision.revision_id,
          opts[:after],
          Keyword.get(opts, :limit, @entry_page)
        )

      {:ok,
       revision
       |> revision_view(head.revision_number)
       |> Map.merge(%{
         entries: Enum.map(rows, &entry_view/1),
         entry_total: Ledger.entry_count(revision.revision_id),
         next_after: next_after
       })
       |> ActorNames.named(mission_id)}
    end
  end

  @doc """
  Combined change from revision `from` to revision `to` (`from < to`), one page of entities
  (`opts[:limit]`, default #{@entry_page}, after `opts[:after]` as `{kind, entity_id}`): `entries`,
  `entry_total` (entities with a net change) and `next_after` (nil on the last page).
  """
  @spec compare(String.t(), pos_integer(), pos_integer(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def compare(mission_id, from, to, opts \\ [])

  def compare(mission_id, from, to, opts)
      when is_integer(from) and is_integer(to) and from < to do
    with {:ok, _} <- Ledger.fetch_revision(mission_id, from),
         {:ok, _} <- Ledger.fetch_revision(mission_id, to) do
      {groups, next_after} =
        Ledger.compare_page(
          mission_id,
          from,
          to,
          opts[:after],
          Keyword.get(opts, :limit, @entry_page)
        )

      {:ok,
       %{
         entries: groups |> Enum.map(&fold_group/1) |> Enum.reject(&no_change?/1),
         entry_total: Ledger.compare_count(mission_id, from, to),
         next_after: next_after && cursor(next_after)
       }
       |> ActorNames.named(mission_id)}
    end
  end

  def compare(_mission_id, _from, _to, _opts), do: {:error, :invalid_range}

  defp cursor({kind, entity_id}), do: kind <> ":" <> entity_id

  @doc """
  The revisions whose entries touch one entity, newest first, a page of them (`opts[:limit]`,
  default 25, below `opts[:before]`): each revision's summary plus that entity's entries in it, and
  `next_before` (the revision number to continue below, nil on the last page).
  """
  @spec entity_revisions(String.t(), String.t(), String.t(), String.t(), keyword()) :: map()
  def entity_revisions(organization_id, mission_id, kind, entity_id, opts \\ []) do
    touching(organization_id, mission_id, [kind], entity_id, Keyword.put_new(opts, :limit, 25))
  end

  @doc "The newest `count` revisions touching an entity under any of `kinds`, as `entity_revisions/5`."
  @spec recent_revisions(String.t(), String.t(), [String.t()], String.t(), pos_integer()) :: [
          map()
        ]
  def recent_revisions(organization_id, mission_id, kinds, entity_id, count) do
    organization_id
    |> touching(mission_id, kinds, entity_id, limit: count)
    |> Map.fetch!(:revisions)
  end

  defp touching(organization_id, mission_id, kinds, entity_id, opts) do
    head = Ledger.ensure_head(organization_id, mission_id)
    limit = Keyword.fetch!(opts, :limit)

    {numbers, more?} =
      Ledger.entity_revision_numbers(mission_id, kinds, entity_id, opts[:before], limit)

    summaries = Ledger.revisions_by_numbers(mission_id, numbers)

    entries =
      mission_id
      |> Ledger.entity_entries_in(kinds, entity_id, numbers)
      |> Enum.group_by(& &1.revision_number)

    revisions =
      for number <- numbers, revision = summaries[number] do
        revision
        |> revision_view(head.revision_number)
        |> Map.put(:entries, entries |> Map.get(number, []) |> Enum.map(&entry_view/1))
      end

    ActorNames.named(
      %{revisions: revisions, next_before: if(more?, do: List.last(numbers))},
      mission_id
    )
  end

  defp fold_group(%{kind: kind, entity_id: entity_id} = group) do
    %{
      kind: kind,
      entity_id: entity_id,
      revisions: group.revisions,
      op: fold_op(group.first_before, group.last_after),
      fields: Document.diff(group.first_before, group.last_after)
    }
  end

  # A document that flattens to the same fields at both ends changed nothing.
  defp no_change?(%{fields: [], op: :update}), do: true
  defp no_change?(_group), do: false

  defp fold_op(nil, nil), do: :none
  defp fold_op(nil, _after), do: :create
  defp fold_op(_before, nil), do: :delete
  defp fold_op(_before, _after), do: :update

  defp change_set_view(nil), do: nil

  defp change_set_view(set) do
    changes = ChangeSetStore.changes(set.change_set_id)
    withdrawn = ChangeSetStore.changes(set.change_set_id, ["withdrawn"])
    ops = (changes ++ withdrawn) |> Enum.map(& &1.change_id) |> ChangeSetStore.ops_for_changes()

    %{
      id: set.change_set_id,
      version: set.version,
      state: known(set.state),
      base_revision: set.base_revision_number,
      opened_at: set.opened_at,
      opened_by: actor(set.opened_by),
      staged_count: length(changes),
      # QA-12701: the ops the staged changes hold, and the most one set holds, so a console can say
      # before it stages that a batch will not fit.
      op_count: staged_op_count(changes, ops),
      op_limit: Limits.max_set_ops(),
      changes: Enum.map(changes, &change_view(&1, ops)),
      withdrawn: Enum.map(withdrawn, &change_view(&1, ops)),
      authors: changes |> Enum.map(& &1.author) |> Enum.uniq() |> Enum.map(&actor/1),
      submitted_by: actor(set.submitted_by),
      submitted_at: set.submitted_at,
      reason: set.reason,
      approval_required: approval_required?(set.policy_document),
      # A reviewer's decisions only: a direct apply's not_required record (#117 step 2) is no review;
      # it's in the four-eyes record (ReviewRecord.decisions/2) and the audit (#239).
      reviews:
        set.change_set_id
        |> ChangeSetStore.reviews()
        |> Enum.reject(&(&1.decision == "not_required"))
        |> Enum.map(&review_view/1),
      failure: set.failure_document,
      applied_revision: set.applied_revision_number
    }
  end

  defp staged_op_count(changes, ops),
    do: changes |> Enum.map(&length(Map.get(ops, &1.change_id, []))) |> Enum.sum()

  defp change_view(change, ops_by_change) do
    ops = Map.get(ops_by_change, change.change_id, [])

    %{
      id: change.change_id,
      summary: change.summary,
      author: actor(change.author),
      staged_at: change.staged_at,
      source: change.source,
      state: known(change.state),
      ops:
        Enum.map(ops, fn op ->
          %{
            id: op.op_id,
            kind: op.kind,
            entity_id: op.entity_id,
            action: known(op.action),
            paths: op.touched_paths,
            payload: op.payload
          }
        end)
    }
  end

  defp review_view(review) do
    %{
      decision: known(review.decision),
      actor: actor(review.actor),
      comment: review.comment,
      decided_at: review.decided_at
    }
  end

  defp revision_view(revision, head_number) do
    %{
      revision: revision.revision_number,
      kind: known(revision.kind),
      live: revision.revision_number == head_number,
      applied_at: revision.applied_at,
      applied_by: actor(revision.applied_by),
      reason: revision.reason,
      summary: revision.summary,
      entry_count: revision.entry_count,
      change_set_id: revision.change_set_id,
      rolls_back_to: revision.rolls_back_to,
      approvals:
        Enum.map(revision.approvals, fn approval ->
          %{
            actor: actor(approval["actor"]),
            comment: approval["comment"],
            decided_at: parse_time(approval["decided_at"])
          }
        end),
      activation_id: revision.activation_id,
      generation: revision.generation
    }
  end

  defp entry_view(entry) do
    %{
      revision: entry.revision_number,
      kind: entry.kind,
      entity_id: entry.entity_id,
      op: known(entry.op),
      paths: entry.paths,
      fields: Document.diff(entry.before, entry.after),
      before: entry.before,
      after: entry.after
    }
  end

  @known Map.new(
           ~w(open in_review applied discarded staged withdrawn create update delete
              approved sent_back baseline change_set rollback),
           &{&1, String.to_atom(&1)}
         )

  defp known(value), do: Map.fetch!(@known, value)

  defp approval_required?(%{"approval_required" => required}), do: required
  defp approval_required?(_policy), do: nil

  defp actor(nil), do: nil
  defp actor(%{"kind" => kind, "id" => id} = doc), do: %{kind: kind, id: id, name: doc["name"]}

  defp parse_time(nil), do: nil

  defp parse_time(value) do
    case DateTime.from_iso8601(value) do
      {:ok, time, _offset} -> time
      _ -> nil
    end
  end
end
