defmodule Cadence.Attention.Issues.Builder do
  @moduledoc """
  Builds `Contracts.Issue`s from the raw items of a source (the maps its `items/2` returns): the
  assembly every source's `issues/1` shares, reached through `Cadence.Attention.Issues.build/4`
  and `assemble/5`.

  A source ranks its items by exporting `rank/2`, `{priority, state, due_at}` from the item and
  `now`; without one the default applies. `build/4` (the generic path of a source that has no pass
  of its own) ranks P2 (`caution`) with no due time, and its wire `attention` object is the shared
  keys of the item plus the source's own `wire_keys/0` and the `provider` the source names: it carries no
  station, no pass and no pass contribution. A source whose object is richer (the contacts
  sources, which name stations, providers and passes) builds the object itself and calls
  `assemble/5`. A source may also export:

    * `cause_key/1` (default `"<source>:<id>"`) and `supersedes/1` (default none);
    * `pass_refs/1` (default: the item's `provider_reservation_id`).

  The issue's `fields` carry the source's wire vocabulary: `source`, the `attention` object, and the
  raw `item` (for callers that need a source's own keys).
  """

  alias Cadence.Attention.Issues.Contracts.{Action, Issue, Query, Source}

  @no_station %{ref: nil, id: nil, code: nil, name: nil}

  @doc """
  Issues for `items` of source `module`, at `query.now`; `[]` for no items.

  Option `:providers`, a map of provider id to `%{id, name}` for the items that name a provider
  (`%{}`; an unnamed provider has `name: nil`). The source's own keys on the wire object are its
  `wire_keys/0`.
  """
  @spec build(module(), [map()], Query.t(), keyword()) :: [Issue.t()]
  def build(_module, [], _query, _opts), do: []

  def build(module, items, %Query{} = query, opts) do
    Enum.map(items, fn item ->
      assemble(module, item, object(module, item, opts), query.now, &default_rank/2)
    end)
  end

  @doc """
  The issue of one raw `item` of `module`, with its wire `attention` object and `default_rank`
  (`(item, now) -> {priority, state, due_at}`, used when the source has no `rank/2`).
  """
  @spec assemble(module(), map(), map(), DateTime.t(), (map(), DateTime.t() -> tuple())) ::
          Issue.t()
  def assemble(module, item, attention, now, default_rank) do
    {priority, state, due_at} = rank(module, item, now, default_rank)
    source = item.source

    %Issue{
      source: source,
      key: item.id,
      id: item_id(item),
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
      fields: %{source: source, attention: attention, item: item}
    }
  end

  @doc "The queue id of an attention item: `attention:<source>:<id>`."
  @spec item_id(map()) :: binary()
  def item_id(%{source: source, id: id}), do: "attention:#{source}:#{id}"

  # The wire `attention` object of an item that has no station, pass or contribution of its own.
  defp object(module, item, opts) do
    providers = Keyword.get(opts, :providers, %{})

    %{
      id: item.id,
      source: item.source,
      conflict: Map.get(item, :conflict),
      state: item.state,
      acknowledged_by: Map.get(item, :acknowledged_by),
      contact_id: Map.get(item, :contact_id),
      reservation_id: Map.get(item, :provider_reservation_id),
      station: @no_station,
      provider: provider(Map.get(item, :provider_id), providers),
      starts_at: Map.get(item, :starts_at),
      raised_at: item.raised_at,
      provider_message: Map.get(item, :provider_message),
      resolution: Map.get(item, :resolution),
      release: nil
    }
    |> Map.merge(Map.take(item, wire_keys(module)))
  end

  defp wire_keys(module),
    do: if(Source.implements?(module, :wire_keys, 0), do: module.wire_keys(), else: [])

  defp provider(nil, _providers), do: %{id: nil, name: nil}
  defp provider(id, providers), do: Map.get(providers, id, %{id: id, name: nil})

  defp default_rank(_item, _now), do: {2, :caution, nil}

  defp rank(module, item, now, default_rank) do
    if Source.implements?(module, :rank, 2),
      do: module.rank(item, now),
      else: default_rank.(item, now)
  end

  defp optional(module, function, item, default) do
    if Source.implements?(module, function, 1),
      do: apply(module, function, [item]),
      else: default
  end
end
