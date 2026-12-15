defmodule Cadence.Reads.AttentionIssue do
  @moduledoc """
  Builds `Cadence.Platform.Attention.Contracts.Issue`s from the raw items of an attention source
  (the maps its `items/2` returns), the way every source's `issues/1` does.

  A source ranks its own items by exporting `rank/2`, `{priority, state, due_at}` from the item and
  `now`; without one the default applies: P1 (critical) from two hours before the pass starts until
  it ends, else P2, due at the pass start. A source may also export:

    * `cause_key/1` (default `"<source>:<id>"`) and `supersedes/1` (default none);
    * `pass_refs/1` (default: the item's `provider_reservation_id`).

  The issue's `fields` carry the source's wire vocabulary: `source`, the `attention` object, and the
  raw `item` (for callers that need a source's own keys, such as the pass read).
  """

  alias Cadence.Platform.Attention.Contracts.{Action, Issue, Query, Source}
  alias Cadence.Reads.AttentionObject

  @p1_horizon_s 2 * 3600

  @doc "Issues for `items` of source `module`, names resolved once; `[]` for no items."
  @spec build(module(), [map()], Query.t()) :: [Issue.t()]
  def build(_module, [], _query), do: []

  def build(module, items, %Query{} = query) do
    names = AttentionObject.lookups(query.organization_id, query.mission_id, items)
    Enum.map(items, &issue(module, &1, names, query.now))
  end

  @doc "One issue for one raw `item` of `module` (an action's answer, an endpoint's item)."
  @spec present(module(), map(), Query.t()) :: Issue.t()
  def present(module, item, %Query{} = query), do: hd(build(module, [item], query))

  @doc "`{priority, state, due_at}` by the default rule: P1 within two hours of AOS or on the pass."
  @spec default_rank(map(), DateTime.t()) :: {1 | 2 | 3, atom(), DateTime.t() | nil}
  def default_rank(item, now) do
    p1? = within_horizon?(item, now)
    {if(p1?, do: 1, else: 2), state(p1?), Map.get(item, :starts_at)}
  end

  @doc "The state of an issue that is P1 (`critical`) or not (`caution`)."
  @spec state(boolean()) :: :critical | :caution
  def state(true), do: :critical
  def state(false), do: :caution

  @doc "The issue of one raw `item` of `module`, with `names` (`Cadence.Reads.AttentionObject.lookups/3`)."
  @spec issue(module(), map(), map(), DateTime.t()) :: Issue.t()
  def issue(module, item, names, now) do
    {priority, state, due_at} = rank(module, item, now)
    source = item.source

    %Issue{
      source: source,
      key: item.id,
      id: AttentionObject.item_id(item),
      kind: :attention,
      priority: priority,
      state: state,
      cause_key: optional(module, :cause_key, item, "#{source}:#{item.id}"),
      since: item.raised_at,
      due_at: due_at,
      supersedes: optional(module, :supersedes, item, []),
      acknowledged?: item.state == "acknowledged",
      count: 1,
      spacecraft_ids:
        Enum.reject(Map.get(item, :spacecraft_ids) || [Map.get(item, :spacecraft_id)], &is_nil/1),
      pass_refs:
        optional(module, :pass_refs, item, %{
          reservation_id: Map.get(item, :provider_reservation_id),
          scheduled_contact_id: nil
        }),
      actions: Enum.map(module.actions(), fn %Action{name: name} -> name end),
      fields: %{source: source, attention: AttentionObject.object(item, names), item: item}
    }
  end

  defp rank(module, item, now) do
    if Source.implements?(module, :rank, 2),
      do: module.rank(item, now),
      else: default_rank(item, now)
  end

  defp optional(module, function, item, default) do
    if Source.implements?(module, function, 1),
      do: apply(module, function, [item]),
      else: default
  end

  defp within_horizon?(%{starts_at: %DateTime{} = starts_at} = item, now) do
    horizon = DateTime.add(now, @p1_horizon_s, :second)
    DateTime.compare(starts_at, horizon) != :gt and not ended?(Map.get(item, :ends_at), now)
  end

  defp within_horizon?(_item, _now), do: false

  defp ended?(%DateTime{} = ends_at, now), do: DateTime.compare(ends_at, now) != :gt
  defp ended?(_ends_at, _now), do: false
end
