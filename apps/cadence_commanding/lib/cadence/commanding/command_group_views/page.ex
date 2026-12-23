defmodule Cadence.Commanding.CommandGroupViews.Page do
  @moduledoc """
  A command group's targets and events, paged (#795): a group of thousands of targets is never
  sent whole, and never read whole either. The targets are filtered and paged in SQL
  (`MemberStages.targets/4`), and only the members of the page's targets are read; the events are
  paged in SQL (`Rows.events_page/3`).

  - **Targets** are in target order (`index`), filterable by `stage` (a comma list of member
    stages, the target's own), `q` (case-insensitive substring of the name or spacecraft id) and
    `unnamed=true` (the targets with no name, which the console's GO check counts).
    `targets_page.unnamed` is that count over the whole group, not the page.
  - **Events** are chronological. The view carries the latest page, and a cursor walks back to
    older ones.

  A cursor is opaque and bound to the mission, the group and the sort it pages, so one from
  another group, mission or list is `{:error, :invalid_cursor}`.
  """

  alias Cadence.Commanding.CommandGroupViews.{
    Members,
    MemberStages,
    ReleaseRefusals,
    Rows,
    WithdrawnAfterGo
  }

  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.Queue.Groups.CommandGroupEventRow

  @default_targets 100
  @max_targets 500
  @default_events 50
  @max_events 200
  @max_q 100
  @stages ~w(awaiting_go queued_for_contact radiating executed verified no_verifier verify_failed
             release_failed indeterminate canceled rejected excluded)

  @type error :: :invalid_cursor | {:invalid_params, map()}

  @doc """
  The first targets and the latest events of `group`, with their totals: the group read's
  `targets`, `targets_page`, `events` and `events_page`, and the summary of the withdrawn flags.
  """
  @spec first(binary(), binary(), CommandGroup.t()) :: %{
          targets: [map()],
          targets_page: map(),
          events: [map()],
          events_page: map(),
          withdrawn_after_go: map() | nil
        }
  def first(org, mission, %CommandGroup{} = group) do
    {flags, summary} = WithdrawnAfterGo.for_group(org, mission, group)
    {:ok, targets} = targets(org, mission, group, %{}, {flags, summary})
    {:ok, events} = events(mission, group, %{})

    %{
      targets: targets.targets,
      targets_page: %{
        total: targets.total,
        unnamed: Enum.count(group.targets, &unnamed?/1),
        # Changes whenever any target, as a page shows it, does: a live client refetches its pages
        # then. It covers the members' stages, times and reasons, a held lane and a withdrawn flag.
        revision: :erlang.phash2({MemberStages.digest(org, mission, group), flags}),
        next_cursor: targets.next_cursor
      },
      events: events.events,
      events_page: %{total: events.total, next_cursor: events.next_cursor},
      withdrawn_after_go: summary
    }
  end

  @doc """
  A page of targets. `params`: `limit`, `cursor`, `stage`, `q`, `needs_you`, `unnamed` (strings,
  as on the wire). `withdrawn` is `WithdrawnAfterGo.for_group/3`'s answer when the caller has it.
  """
  @spec targets(binary(), binary(), CommandGroup.t(), map(), tuple() | nil) ::
          {:ok, %{targets: [map()], total: non_neg_integer(), next_cursor: binary() | nil}}
          | {:error, error()}
  def targets(org, mission, group, params, withdrawn \\ nil) do
    with {:ok, limit} <- limit(params, @default_targets, @max_targets),
         {:ok, stages} <- stages(params["stage"]),
         {:ok, q} <- query(params["q"]),
         {:ok, needs_you} <- flag(params["needs_you"], "needs_you"),
         {:ok, unnamed} <- flag(params["unnamed"], "unnamed"),
         {:ok, after_index} <- cursor(group, params["cursor"], "targets") do
      page =
        MemberStages.targets(org, mission, group, %{
          stages: stages,
          q: if(q == "", do: nil, else: q),
          needs_you: needs_you,
          unnamed: unnamed,
          after_index: after_index,
          limit: limit
        })

      flags = flags(org, mission, group, page.rows, withdrawn)

      targets =
        org
        |> Members.targets(mission, group, page.rows)
        |> with_refusals(org, mission, group)
        |> Enum.map(&Map.put(&1, :withdrawn_after_go, Map.get(flags, &1.index)))

      {:ok,
       %{
         targets: targets,
         total: page.total,
         next_cursor: if(page.more?, do: encode(group, "targets", List.last(page.rows).index))
       }}
    end
  end

  # The caller's flags for the whole group, or the flags of the page's targets alone.
  defp flags(_org, _mission, _group, _rows, {flags, _summary}), do: flags

  defp flags(org, mission, group, rows, nil) do
    indexes = MapSet.new(rows, & &1.index)

    WithdrawnAfterGo.flags(
      org,
      mission,
      group,
      Enum.filter(group.targets, &(&1["index"] in indexes))
    )
  end

  # Only a page with members reads the group's `released_on_contact` events.
  defp with_refusals([], _org, _mission, _group), do: []

  defp with_refusals(targets, org, mission, group) do
    releases = Rows.events(mission, group.command_group_id, kinds: ["released_on_contact"])
    ReleaseRefusals.put(targets, releases, org, mission)
  end

  @doc """
  A page of events, newest last, optionally only of some `kind`s (a comma list). A cursor is the
  page before the one it came from.
  """
  @spec events(binary(), CommandGroup.t(), map()) ::
          {:ok, %{events: [map()], total: non_neg_integer(), next_cursor: binary() | nil}}
          | {:error, error()}
  def events(mission, %CommandGroup{} = group, params) do
    with {:ok, limit} <- limit(params, @default_events, @max_events),
         {:ok, kinds} <- kinds(params["kind"]),
         {:ok, before_key} <- cursor(group, params["cursor"], "events") do
      page =
        Rows.events_page(mission, group.command_group_id,
          kinds: kinds,
          limit: limit,
          before: before(before_key)
        )

      {:ok,
       %{
         events: page.events,
         total: page.total,
         next_cursor: if(page.more?, do: encode(group, "events", key(hd(page.events))))
       }}
    end
  end

  defp before(nil), do: nil
  defp before([at, id]), do: {DateTime.from_unix!(at, :microsecond), id}

  defp key(%{at: at, id: id}), do: [DateTime.to_unix(at, :microsecond), id]

  defp limit(params, default, max) do
    case params["limit"] do
      nil ->
        {:ok, default}

      value when is_binary(value) ->
        case Integer.parse(value) do
          {n, ""} when n in 1..max//1 -> {:ok, n}
          _other -> invalid("limit", "must be an integer from 1 to #{max}")
        end

      value when is_integer(value) and value in 1..max//1 ->
        {:ok, value}

      _other ->
        invalid("limit", "must be an integer from 1 to #{max}")
    end
  end

  defp stages(nil), do: {:ok, nil}

  defp stages(value) when is_binary(value) do
    stages = String.split(value, ",", trim: true)

    if stages != [] and Enum.all?(stages, &(&1 in @stages)),
      do: {:ok, stages},
      else: invalid("stage", "must be a comma list of #{Enum.join(@stages, " | ")}")
  end

  defp stages(_value), do: invalid("stage", "must be a comma list of target stages")

  defp kinds(nil), do: {:ok, nil}

  defp kinds(value) when is_binary(value) do
    kinds = String.split(value, ",", trim: true)

    if kinds != [] and Enum.all?(kinds, &(&1 in CommandGroupEventRow.kinds())),
      do: {:ok, kinds},
      else:
        invalid(
          "kind",
          "must be a comma list of #{Enum.join(CommandGroupEventRow.kinds(), " | ")}"
        )
  end

  defp kinds(_value), do: invalid("kind", "must be a comma list of event kinds")

  defp flag(nil, _field), do: {:ok, false}
  defp flag("true", _field), do: {:ok, true}
  defp flag("false", _field), do: {:ok, false}
  defp flag(_value, field), do: invalid(field, "must be true or false")

  # A target with no name to show: what the console's GO check counts (nil or empty).
  defp unnamed?(%{"name" => name}), do: is_nil(name) or name == ""
  defp unnamed?(_target), do: true

  defp query(nil), do: {:ok, nil}

  defp query(value) when is_binary(value) and byte_size(value) <= @max_q,
    do: {:ok, String.downcase(String.trim(value))}

  defp query(_value), do: invalid("q", "must be text of at most #{@max_q} characters")

  defp encode(group, sort, key) do
    %{"m" => group.mission_id, "g" => group.command_group_id, "s" => sort, "k" => key}
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

  defp cursor(_group, nil, _sort), do: {:ok, nil}

  defp cursor(group, cursor, sort) when is_binary(cursor) do
    with {:ok, raw} <- Base.url_decode64(cursor, padding: false),
         {:ok, %{"m" => mission, "g" => id, "s" => ^sort, "k" => key}} <- Jason.decode(raw),
         true <- mission == group.mission_id and id == group.command_group_id,
         true <- valid_key?(sort, key) do
      {:ok, key}
    else
      _foreign_or_malformed -> {:error, :invalid_cursor}
    end
  end

  defp cursor(_group, _cursor, _sort), do: {:error, :invalid_cursor}

  defp valid_key?("targets", key), do: is_integer(key)
  defp valid_key?("events", [at, id]), do: is_integer(at) and is_binary(id)
  defp valid_key?(_sort, _key), do: false

  defp invalid(field, message), do: {:error, {:invalid_params, %{field => message}}}
end
