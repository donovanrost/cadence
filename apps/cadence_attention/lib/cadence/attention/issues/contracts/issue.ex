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
    * `spacecraft_ids`: the craft it names; the consumer names them.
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
          pass_refs: %{reservation_id: binary() | nil, scheduled_contact_id: binary() | nil},
          actions: [Action.name()],
          fields: map()
        }
end
