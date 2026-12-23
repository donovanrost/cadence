defmodule Cadence.Attention.Issues.Contracts.Issue do
  @moduledoc """
  One thing that needs an operator, as a source reports it, already grouped by cause.

  Every field the generic merge reads is here; the merge never reads `fields`, which is the source's
  own wire vocabulary (the console decodes it per kind).

    * `source` and `key`: the registered source and the id inside it (the `:id` of
      `/attention/:source/:id/...`). `id` is the queue row id.
    * `priority`: 1, 2 or 3, assigned by the source under the U11 rules.
    * `cause_key`: what this issue is about. Another issue may hide it by naming it in
      `supersedes` (an apply failure hides "the runtime isn't applied").
    * `since` and `due_at`: when it began and when it is consequential; `nil` sorts last.
    * `acknowledged?`: someone has seen it. Within a priority, acknowledged issues go after the
      rest (U21).
    * `lead?`: on a full tie it goes first (a mode change explains the alarms after it).
    * `spacecraft_ids`: the craft it names; the consumer names them. An issue that groups many
      targets under one cause carries a **first page** of them (`members/2`, at most
      `member_page_size/0`, the worst or most recent first, in the order the source ranks them)
      and the total in `member_count`; without `member_count` the issue names exactly its
      `spacecraft_ids`. The full list is the consumer's paged read of the group, never part of
      the issue.
    * `pass_refs`: the reservation and scheduled contact a pass row finds it by.
    * `actions`: the actions the source supports for it.
  """

  alias Cadence.Attention.Issues.Contracts.Action

  @enforce_keys [:source, :key, :id, :kind, :priority, :state]
  defstruct source: nil,
            key: nil,
            id: nil,
            kind: nil,
            priority: 2,
            state: :caution,
            cause_key: nil,
            since: nil,
            due_at: nil,
            supersedes: [],
            acknowledged?: false,
            lead?: false,
            count: 1,
            spacecraft_ids: [],
            member_count: nil,
            pass_refs: %{reservation_id: nil, scheduled_contact_id: nil},
            actions: [],
            fields: %{}

  @type t :: %__MODULE__{
          source: String.t(),
          key: String.t(),
          id: String.t(),
          kind: atom(),
          priority: 1 | 2 | 3,
          state: :critical | :caution | :info | :stale | :off,
          cause_key: String.t() | nil,
          since: DateTime.t() | nil,
          due_at: DateTime.t() | nil,
          supersedes: [String.t()],
          acknowledged?: boolean(),
          lead?: boolean(),
          count: non_neg_integer(),
          spacecraft_ids: [String.t()],
          member_count: non_neg_integer() | nil,
          pass_refs: %{reservation_id: binary() | nil, scheduled_contact_id: binary() | nil},
          actions: [Action.name()],
          fields: map()
        }

  @member_page_size 10

  @doc "The most craft an issue carries in `spacecraft_ids` when it names more than that."
  @spec member_page_size() :: pos_integer()
  def member_page_size, do: @member_page_size

  @doc """
  The `spacecraft_ids` and `member_count` of an issue that groups many targets: the first
  `member_page_size/0` of `ranked` (worst or most recent first) and `total`, which defaults to
  the length of `ranked`. A source that reads only the first page passes the total it counted.
  """
  @spec members([String.t()], non_neg_integer() | nil) :: %{
          spacecraft_ids: [String.t()],
          member_count: non_neg_integer()
        }
  def members(ranked, total \\ nil),
    do: %{
      spacecraft_ids: Enum.take(ranked, @member_page_size),
      member_count: total || length(ranked)
    }

  @doc "How many craft the issue names in all: `member_count`, else the craft it carries."
  @spec member_count(t()) :: non_neg_integer()
  def member_count(%__MODULE__{member_count: nil, spacecraft_ids: ids}), do: length(ids)
  def member_count(%__MODULE__{member_count: count}), do: count
end
