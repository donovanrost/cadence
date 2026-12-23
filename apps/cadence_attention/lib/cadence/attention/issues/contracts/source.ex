defmodule Cadence.Attention.Issues.Contracts.Source do
  @moduledoc """
  The read side of an attention source: what one area says needs an operator, for one mission.

  An area implements this on a module of its own read feature and the composition root lists the
  module under `config :cadence_attention, :attention_sources`. Attention names no source.

    * `source/0`: the registered name (the `:source` of `/attention/:source/:id/...`).
    * `actions/0`: the operator actions the source supports; `[]` for a read-only source.
    * `issues/1`: the open and acknowledged issues, one per cause, with their own priority.

  Optional:

    * `counts/2` and `resolved_since/3`: `%{open, acknowledged}` (cheap enough for `/counts`) and
      the rows closed since a time (maps with `:id`, `:source`, `:resolved_by`, `:action`,
      `:resolved_at`). A source without `counts/2` is not in `/counts`; one without a resolution
      read closes nothing (the queue's alarms, stale craft and the like end when their cause does).
    * `meta/1`: facts about the load that belong to no issue (the staleness threshold, a truncated
      alarm list), merged into the load's `meta` for the console.
    * `resolved/2`: `resolved_since/3` for a source whose answer depends on the query's `now`.
    * `pass_attached?/0` (and `pass_issues/1` when the pass read sees more than `issues/1`): the
      source's issues carry `pass_refs` and show on pass rows.
    * `pass_issues_for/2`: the same issues for given passes only, read by key (`%{reservation_ids,
      scheduled_contact_ids}`) so the pass read costs the page, not the mission's open set. A source
      that has it is asked this and neither of the two above.
    * `issue/2`: one issue by key, when that is cheaper than filtering `issues/1`.
    * `outcome/4` and `error/3`: build the answer to an action from what the `Actor` wrote. Reads
      builds the item; it writes nothing.
    * `superseded_by/0`: sources whose open issues hide this source's in `/counts` too.
    * `timeout_ms/0`: how long the source has to answer one read (default: the configured
      `:source_timeout_ms`, 3 s). A source that is not done in time is left out of the load and
      named in its `degraded` list.

  Rules every source keeps (a load reads the sources in parallel, `Issues.Run`):

    * Callbacks run in a process of their own, with others' callbacks running at the same time.
      Keep nothing in the process dictionary; a read two sources (or a source's `issues/1` and
      `resolved/2`) share goes through `Cadence.Platform.ReadMemo.fetch/2`, which is single-flight
      across them.
    * `counts/2` must not build issues: it reads a count (a `COUNT`, a `GROUP BY`, a small
      memoized read). A source that cannot count cheaply leaves `counts/2` out. A root test holds
      each count equal to the open and acknowledged issues of the same world.
    * A callback may raise or run out of time: the load then shows what the other sources said and
      says which could not be read. It never shows the empty queue as nominal.

  Inversion (DEC-SP-4): config :cadence_attention, :attention_sources
  """

  alias Cadence.Attention.Issues.Contracts.{Action, Issue, Query, Resolution}

  @type pass_keys :: %{
          reservation_ids: [binary()],
          scheduled_contact_ids: [binary()]
        }

  @callback source() :: String.t()
  @callback actions() :: [Action.t()]
  @callback issues(Query.t()) :: [Issue.t()]
  @callback counts(org :: binary(), mission :: binary()) ::
              %{open: non_neg_integer(), acknowledged: non_neg_integer()}
  @callback resolved_since(org :: binary(), mission :: binary(), since :: DateTime.t()) ::
              [map()]
  @callback meta(Query.t()) :: map()
  @callback resolved(Query.t(), since :: DateTime.t()) :: [map()]
  @callback pass_attached?() :: boolean()
  @callback pass_issues(Query.t()) :: [Issue.t()]
  @callback pass_issues_for(Query.t(), pass_keys()) :: [Issue.t()]
  @callback issue(Query.t(), key :: binary()) :: Issue.t() | nil
  @callback outcome(Action.name(), Query.t(), before :: Issue.t() | nil, outcome :: term()) ::
              {:ok, Issue.t() | Resolution.t()}
              | {:ok, Issue.t() | Resolution.t(), extra :: map()}
              | {:accepted, Issue.t() | Resolution.t(), extra :: map()}
  @callback error(Action.name(), Query.t(), reason :: term()) :: term()
  @callback superseded_by() :: [String.t()]
  @callback wire_keys() :: [atom()]
  @callback timeout_ms() :: pos_integer()

  @optional_callbacks counts: 2,
                      resolved_since: 3,
                      meta: 1,
                      resolved: 2,
                      pass_attached?: 0,
                      pass_issues: 1,
                      pass_issues_for: 2,
                      issue: 2,
                      outcome: 4,
                      error: 3,
                      superseded_by: 0,
                      wire_keys: 0,
                      timeout_ms: 0

  @doc "Whether `module` implements the optional callback `function/arity` (loads the module first)."
  @spec implements?(module(), atom(), arity()) :: boolean()
  def implements?(module, function, arity),
    do: Code.ensure_loaded?(module) and function_exported?(module, function, arity)
end
