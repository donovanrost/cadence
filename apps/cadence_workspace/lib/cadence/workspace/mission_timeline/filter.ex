defmodule Cadence.Workspace.MissionTimeline.Filter do
  @moduledoc """
  The Timeline's console kind and spacecraft as predicates of each store's own query, so a filtered
  page reads only rows that can be on it (QA-2311) instead of the newest thousands of both stores
  filtered after the merge.

  Each function returns an `Ecto.Query.dynamic/2` over a row of one store (`:projected` is
  `workspace.mission_events`, `:operational` is `platform.operational_events`), or `nil` for "no
  filter".

    * `console_kind/2` is exact: `workspace.timeline_console_kind/3` is `EventLog.Classify.kind/1`
      in SQL (a test holds them equal), and an operational row is classified by what it projects
      to (`workspace.timeline_category/2`, source record kind `operational_event`).
    * `spacecraft/2` (the projected store; the operational store reads a spacecraft by index probe,
      `EventQuery`'s `:spacecraft_probe`) is a superset of the spacecraft an entry resolves to (its own id, else the one
      spacecraft of its source endpoints, as `MissionTimeline` enriches it); the timeline applies
      the exact rule to the rows read, so a row the predicate lets through and the rule drops costs
      a row, never a wrong page.
  """

  import Ecto.Query

  alias Cadence.Workspace.EventSentences

  @type store :: :projected | :operational

  @spec console_kind([binary()] | nil, store()) :: Ecto.Query.dynamic_expr() | nil
  def console_kind(kinds, _store) when kinds in [nil, []], do: nil

  def console_kind(kinds, :projected) do
    dynamic(
      [row],
      fragment(
        "workspace.timeline_console_kind(?, ?, ?) = ANY(?)",
        row.kind,
        row.source_record_kind,
        row.category,
        type(^kinds, {:array, :string})
      )
    )
  end

  def console_kind(kinds, :operational) do
    dynamic(
      [row],
      fragment(
        "workspace.timeline_console_kind(?, 'operational_event', workspace.timeline_category(?, ?)) = ANY(?)",
        row.kind,
        row.category,
        row.kind,
        type(^kinds, {:array, :string})
      )
    )
  end

  @doc """
  Rows that may belong to `spacecraft_ids`: stamped with one of them, or stamped with none and
  carrying one of `source_endpoint_refs` (their endpoints).
  """
  @spec spacecraft([binary()] | nil, [binary()]) :: Ecto.Query.dynamic_expr() | nil
  def spacecraft(nil, _source_endpoint_refs), do: nil

  def spacecraft(spacecraft_ids, source_endpoint_refs) do
    own = dynamic([row], row.spacecraft_id in ^spacecraft_ids)

    unstamped =
      dynamic(
        [row],
        is_nil(row.spacecraft_id) and
          (row.source_endpoint_ref in ^source_endpoint_refs or
             fragment(
               "? #> '{value,scope,source_endpoint_refs}' \\?| ?",
               row.metadata_document,
               type(^source_endpoint_refs, {:array, :string})
             ) or
             fragment(
               "? #> '{value,payload,source_endpoint_refs}' \\?| ?",
               row.metadata_document,
               type(^source_endpoint_refs, {:array, :string})
             ))
      )

    dynamic(^own or ^unstamped)
  end

  @doc """
  Rows whose shown severity may be at or above `floor` (`:caution | :critical`; `nil` for none).

  A superset of the exact rule (`EventLog.Classify.severity/1` and the sentence's severity, which
  the page applies to the rows read): the stored severity, plus the kinds whose sentence raises it
  to caution (`EventSentences.caution_kinds/0`). A status that clears an event, or a sentence that
  calms it, only lowers a severity, so the exact check drops those rows after the read.
  """
  @spec severity_at_least(:caution | :critical | nil, store()) :: Ecto.Query.dynamic_expr() | nil
  def severity_at_least(nil, _store), do: nil

  def severity_at_least(:critical, _store),
    do: dynamic([row], row.severity in ["error", "critical"])

  def severity_at_least(:caution, _store) do
    kinds = EventSentences.caution_kinds()
    dynamic([row], row.severity in ["warning", "error", "critical"] or row.kind in ^kinds)
  end

  @doc """
  Rows whose raw kind is one of `exact` or starts with one of `prefixes`; `nil` when both are
  empty. The prefixes are matched literally (`_` and `%` in a kind are not wildcards).
  """
  @spec raw_kinds([binary()], [binary()], store()) :: Ecto.Query.dynamic_expr() | nil
  def raw_kinds([], [], _store), do: nil
  def raw_kinds(exact, [], _store), do: dynamic([row], row.kind in ^exact)

  def raw_kinds(exact, prefixes, _store) do
    patterns = Enum.map(prefixes, &(escape_like(&1) <> "%"))
    like = dynamic([row], fragment("? LIKE ANY(?)", row.kind, type(^patterns, {:array, :string})))

    if exact == [], do: like, else: dynamic([row], row.kind in ^exact or ^like)
  end

  defp escape_like(prefix), do: String.replace(prefix, ["\\", "%", "_"], &("\\" <> &1))

  @doc "Both predicates, ANDed; `nil` when neither filters."
  @spec both(Ecto.Query.dynamic_expr() | nil, Ecto.Query.dynamic_expr() | nil) ::
          Ecto.Query.dynamic_expr() | nil
  def both(nil, other), do: other
  def both(other, nil), do: other
  def both(left, right), do: dynamic(^left and ^right)
end
