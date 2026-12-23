defmodule Cadence.Fleet.ChangeSets.Limits do
  @moduledoc """
  The bounds that make a change set, its preview and a rollback finite (QA-12701, R130).

  Every list a console read derives from a stored set is bounded by one of these, so a reader can
  stay strict and an approver never reads a cut list. A request past a bound is refused with a
  word (`:change_set_full`, `:rollback_too_large`, an `invalid_op` for a document); nothing is
  trimmed.

  - `max_set_ops/0`: ops one stored change set holds, and ops one stage call may carry. It is also
    the most ledger entries one rollback may undo, so a set at the bound can always be rolled back.
    1,000 (DEC-ORCH-9): a mission has at most 1,024 SCIDs, so the kinds that grow with the fleet
    (spacecraft, overrides) cannot exceed about 2,048 ops; the measured per-op cost (QA-13001 in
    `docs/qa/AUDIT.md`) puts a preview of 1,000 ops at the edge of the `data` class.
  - `max_document_paths/0`: leaf paths of one configuration document (lists and scalars are leaves).
    500 is more than 4x the largest real value (a profile has 11 schema fields, an override document
    about 30 leaves, a spacecraft 5; DEC-R130-1 in `docs/qa/DECISIONS.md`).
    A diff lists the union of two documents' paths, so a field list is at most twice this.
  - `keep_sample/0`: craft a preview effect names for why they keep their value; the rest are counted.
  """

  alias Cadence.Fleet.ChangeSets.Contracts.Document

  @max_set_ops 1_000
  @max_document_paths 500
  @keep_sample 50
  @check_items_per_op 10

  @doc "Ops one stored change set holds."
  @spec max_set_ops() :: pos_integer()
  def max_set_ops, do: @max_set_ops

  @doc "Ledger entries one rollback may undo."
  @spec max_rollback_entries() :: pos_integer()
  def max_rollback_entries, do: @max_set_ops

  @doc "Leaf paths of one configuration document."
  @spec max_document_paths() :: pos_integer()
  def max_document_paths, do: @max_document_paths

  @doc "Fields one diff or revision entry lists: the union of two documents' paths."
  @spec max_diff_fields() :: pos_integer()
  def max_diff_fields, do: 2 * @max_document_paths

  @doc """
  Items one preview check lists: a conflict or an error is one per op, and each hold kind adds at
  most one per entry, so at most `#{@check_items_per_op}` per op.
  """
  @spec max_check_items() :: pos_integer()
  def max_check_items, do: @check_items_per_op * @max_set_ops

  @doc "Craft named, per effect, among those that keep their value."
  @spec keep_sample() :: pos_integer()
  def keep_sample, do: @keep_sample

  @doc """
  `:ok` when `document` has at most `max_document_paths/0` leaf paths, else the field error a kind
  op is refused with.
  """
  @spec check_document(map() | nil) :: :ok | {:error, [map()]}
  def check_document(document) do
    if map_size(Document.flatten(document)) <= @max_document_paths,
      do: :ok,
      else:
        {:error, [%{path: "", message: "At most #{@max_document_paths} fields in one document"}]}
  end
end
