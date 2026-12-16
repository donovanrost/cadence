defmodule Cadence.Attention.Issues do
  @moduledoc """
  What needs an operator, across every area (ADR-026 section 5, DECISIONS #54).

  Each area registers sources (`Contracts.Source`, the read side) and actors (`Contracts.Actor`, the
  write side) at composition; this module collects their issues, merges them (`Attention.Merge`),
  counts them, finds the ones a pass row shows and dispatches an operator action to the actor of the
  source that issued the item. It knows no source, no area and no flight fact.

  Updates publish `:attention_changed` on the mission's read-updates topic (the actors do).
  """

  alias Cadence.Attention.Issues.Contracts.{Action, Issue, Query, Resolution, Source}
  alias Cadence.Attention.Issues.{Builder, Merge, Registry}
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.ReadMemo

  @resolved_window_s 60

  @doc """
  `{:ok, loaded}`: the merged open and acknowledged `issues`, those `resolved` in the last 60 s (for
  the fade-out), `counts` (`%{open, acknowledged}` of the issues of the sources that count, as `counts/2` has them), `priorities` (`Merge.counts/2`),
  the sources' `meta` merged, `observed_at` and, with `members: true`, the `members` the directory
  names for the craft the issues name (`%{id => member}`). Option `:now`.
  """
  @spec load(Scope.t(), binary(), keyword()) :: {:ok, map()} | {:error, term()}
  def load(%Scope{} = scope, mission_id, opts \\ []) do
    with :ok <- authorize(scope, mission_id) do
      now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
      query = Query.new(scope, mission_id, now)
      since = DateTime.add(now, -@resolved_window_s, :second)

      # One memo per load, so a source reads once for its issues and its resolutions. Nothing here
      # writes.
      ReadMemo.with_memo(fn ->
        issues = Registry.sources() |> Enum.flat_map(& &1.issues(query)) |> Merge.merge()
        members = members(query, issues, Keyword.get(opts, :members, false))

        {:ok,
         %{
           issues: issues,
           resolved: Enum.flat_map(Registry.sources(), &resolved(&1, query, since)),
           counts: derived_counts(issues),
           priorities: Merge.counts(issues, members && MapSet.new(Map.keys(members))),
           meta: meta(query),
           observed_at: now,
           members: members || %{}
         }}
      end)
    end
  end

  # The counts of the issues in hand, so a load asks no source again; `counts/2` is the cheap
  # path for `/counts`. As there, only the sources that count: the queue's own kinds are not
  # "needs acknowledgement" issues.
  defp derived_counts(issues) do
    counted =
      Registry.sources()
      |> Enum.filter(&Source.implements?(&1, :counts, 2))
      |> MapSet.new(& &1.source())

    issues = Enum.filter(issues, &MapSet.member?(counted, &1.source))
    acknowledged = Enum.count(issues, & &1.acknowledged?)
    %{open: length(issues) - acknowledged, acknowledged: acknowledged}
  end

  defp resolved(source, %Query{} = query, since) do
    rows =
      cond do
        Source.implements?(source, :resolved, 2) ->
          source.resolved(query, since)

        Source.implements?(source, :resolved_since, 3) ->
          source.resolved_since(query.organization_id, query.mission_id, since)

        true ->
          []
      end

    Enum.map(rows, &Resolution.from_row/1)
  end

  defp meta(%Query{} = query) do
    Registry.sources()
    |> Enum.filter(&Source.implements?(&1, :meta, 1))
    |> Enum.reduce(%{}, &Map.merge(&2, &1.meta(query)))
  end

  # The craft the issues name, named once by the directory; `nil` when the caller did not ask.
  defp members(_query, _issues, false), do: nil

  defp members(%Query{} = query, issues, true) do
    case {Registry.directory(), Enum.flat_map(issues, & &1.spacecraft_ids)} do
      {nil, _ids} ->
        %{}

      {_directory, []} ->
        %{}

      {directory, ids} ->
        directory.members(query.organization_id, query.mission_id, Enum.uniq(ids))
    end
  end

  @doc "Open and acknowledged counts across sources; cheap enough for `/counts`."
  @spec counts(binary(), binary()) :: %{open: non_neg_integer(), acknowledged: non_neg_integer()}
  def counts(org, mission_id) do
    by_source =
      ReadMemo.with_memo(fn ->
        Registry.sources()
        |> Enum.filter(&Source.implements?(&1, :counts, 2))
        |> Map.new(&{&1.source(), {&1, &1.counts(org, mission_id)}})
      end)

    by_source
    |> Enum.reject(fn {_name, {module, _counts}} -> superseded?(module, by_source) end)
    |> Enum.map(fn {_name, {_module, counts}} -> counts end)
    |> Enum.reduce(%{open: 0, acknowledged: 0}, fn counts, acc ->
      Map.merge(acc, counts, fn _key, a, b -> a + b end)
    end)
  end

  # A source hides itself from the counts while a superseding source has an open issue.
  defp superseded?(module, by_source) do
    Source.implements?(module, :superseded_by, 0) and
      Enum.any?(module.superseded_by(), fn name ->
        match?({_module, %{open: open}} when open > 0, Map.get(by_source, name))
      end)
  end

  @doc """
  Open and acknowledged issues for the given pass rows (`:id` the reservation, `:scheduled_contact_id`):
  those of the sources that attach to passes (`pass_attached?/0`), whose `pass_refs` match.
  Sources that see more for a pass (`pass_issues/1`) come last.
  """
  @spec for_passes(Scope.t(), binary(), [map()]) :: {:ok, [Issue.t()]} | {:error, term()}
  def for_passes(%Scope{}, _mission_id, []), do: {:ok, []}

  def for_passes(%Scope{} = scope, mission_id, passes) do
    with :ok <- authorize(scope, mission_id) do
      query = Query.new(scope, mission_id, DateTime.utc_now())
      reservations = MapSet.new(passes, & &1.id)

      contacts =
        MapSet.new(
          for pass <- passes, is_binary(pass.scheduled_contact_id), do: pass.scheduled_contact_id
        )

      issues =
        ReadMemo.with_memo(fn ->
          Registry.sources()
          |> Enum.filter(&attached?/1)
          |> Enum.sort_by(&Source.implements?(&1, :pass_issues, 1))
          |> Enum.flat_map(&pass_issues(&1, query))
          |> Enum.filter(&on_pass?(&1, reservations, contacts))
        end)

      {:ok, issues}
    end
  end

  defp attached?(module),
    do: Source.implements?(module, :pass_attached?, 0) and module.pass_attached?()

  defp pass_issues(module, query) do
    if Source.implements?(module, :pass_issues, 1),
      do: module.pass_issues(query),
      else: module.issues(query)
  end

  defp on_pass?(%Issue{pass_refs: refs}, reservations, contacts) do
    MapSet.member?(reservations, refs.reservation_id) or
      MapSet.member?(contacts, refs.scheduled_contact_id)
  end

  @doc "One issue by source and key (the caller authorized the mission), or nil."
  @spec issue(Query.t(), String.t(), binary()) :: Issue.t() | nil
  def issue(%Query{} = query, source, key) do
    case Registry.source(source) do
      {:ok, module} -> issue_of(module, query, key)
      :error -> nil
    end
  end

  defp issue_of(module, query, key) do
    if Source.implements?(module, :issue, 2),
      do: module.issue(query, key),
      else: query |> module.issues() |> Enum.find(&(&1.key == key))
  end

  @doc "How the console words the input of `action` on `source`: `:none`, `:reason`, `:confirmation`."
  @spec input_kind(String.t(), Action.name()) :: Action.input() | :unsupported
  def input_kind(source, action) do
    with {:ok, module} <- Registry.source(source),
         %Action{input: input} <- Enum.find(module.actions(), &(&1.name == action)) do
      input
    else
      _none -> :unsupported
    end
  end

  @doc "Whether `source` is registered with at least one action."
  @spec acts?(term()) :: boolean()
  def acts?(source) when is_binary(source) do
    case Registry.source(source) do
      {:ok, module} -> module.actions() != []
      :error -> false
    end
  end

  def acts?(_source), do: false

  @doc """
  Performs an operator action on the item `source` issued: authorizes `:operate_mission`, finds the
  issue as it was, has the registered actor write, and has the source build the answer. `input` is
  the validated input (`%{reason: text}`, `%{confirmed: true, note: text | nil}`, or `%{}`).
  """
  @spec act(Action.name(), Scope.t(), binary(), String.t(), binary(), map()) ::
          {:ok, Issue.t() | Resolution.t()}
          | {:ok, Issue.t() | Resolution.t(), map()}
          | {:accepted, Issue.t() | Resolution.t(), map()}
          | {:error, term()}
  def act(action, %Scope{} = scope, mission_id, source, key, input) do
    with {:ok, module} <- found(Registry.source(source)),
         {:ok, actor} <- found(Registry.actor(source)),
         :ok <- authorize(scope, mission_id) do
      query = Query.new(scope, mission_id, DateTime.utc_now())
      before = if Source.implements?(module, :issue, 2), do: module.issue(query, key)

      case actor.act(action, source, scope, mission_id, key, input, before) do
        {:ok, outcome} -> module.outcome(action, query, before, outcome)
        {:error, reason} -> {:error, error(module, action, query, reason)}
      end
    end
  end

  defp found({:ok, module}), do: {:ok, module}
  defp found(:error), do: {:error, :attention_item_not_found}

  defp error(module, action, query, reason) do
    if Source.implements?(module, :error, 3),
      do: module.error(action, query, reason),
      else: reason
  end

  @doc """
  Issues for the raw `items` of `source_module` (the maps its `items/2` returns), for a source
  with no station or pass of its own: ranked by the source's `rank/2`, else P2; the wire
  `attention` object carries the source's `wire_keys/0`. Option `:providers`, provider id to
  `%{id, name}` for the items that name a provider. See `Issues.Builder`.
  """
  @spec build(module(), [map()], Query.t(), keyword()) :: [Issue.t()]
  def build(source_module, items, %Query{} = query, opts \\ []),
    do: Builder.build(source_module, items, query, opts)

  @doc """
  The issue of one raw `item` of `source_module` whose wire `attention` object the source built
  itself, ranked by the source's `rank/2`, else by `default_rank`
  (`(item, now) -> {priority, state, due_at}`).
  """
  @spec assemble(module(), map(), map(), DateTime.t(), (map(), DateTime.t() -> tuple())) ::
          Issue.t()
  def assemble(source_module, item, attention, now, default_rank),
    do: Builder.assemble(source_module, item, attention, now, default_rank)

  @doc "The queue id of an attention item: `attention:<source>:<id>`."
  @spec item_id(map()) :: binary()
  def item_id(item), do: Builder.item_id(item)

  @doc "Names for `ids` from the registered directory; `%{}` without one."
  @spec names(binary(), binary(), [binary()]) :: %{binary() => map()}
  def names(_org, _mission, []), do: %{}

  def names(org, mission, ids) do
    case Registry.directory() do
      nil -> %{}
      directory -> directory.names(org, mission, Enum.uniq(ids))
    end
  end

  defp authorize(scope, mission_id),
    do:
      Policy.authorize(scope, :operate_mission, %{
        organization_id: scope.organization_id,
        mission_id: mission_id
      })
end
