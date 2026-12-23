defmodule Cadence.Commanding.CommandGroupViews do
  @moduledoc """
  Command groups for the console (docs/apogee/domain/group-requests.md §6):
  the list (with `awaiting_me` for the Approve queue) and one group with its
  events and per-target progress for Uplink & verify.

  A member's `stage` comes from the existing command status (`Cadence.Commanding.Commands`), so
  Uplink shows exactly what the commands pages show (`CommandGroupViews.Members`); the counts of a
  list row or a group come from SQL (`CommandGroupViews.MemberStages`), the targets and events
  pages from `CommandGroupViews.Page`.
  """

  alias Cadence.Commanding.CommandCatalog
  alias Cadence.Commanding.CommandGroups, as: ControlCommandGroups
  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.CommandGroupViews.{Expiry, MemberCheck, MemberStages, Page, Rows}
  alias Cadence.Commanding.CommandPreflight.{ResolvedArguments, VerifierGroups}
  alias Cadence.Commanding.Queue

  @spec list(binary(), binary(), binary() | nil, keyword()) :: [map()]
  def list(org, mission, viewer_id, opts \\ []) do
    groups =
      Rows.list(org, mission,
        states: Keyword.get(opts, :states),
        limit: Keyword.get(opts, :limit, 100)
      )

    org
    |> rows(mission, groups, viewer_id)
    |> filter(Keyword.get(opts, :awaiting_me), Keyword.get(opts, :mine), viewer_id)
  end

  @doc """
  U69 A5: the Commands list, searched and paged (`CommandGroups.Search`): `{:ok, %{groups,
  next_cursor}}` or `{:error, :invalid_cursor}`.
  """
  @spec page(binary(), binary(), binary() | nil, keyword()) ::
          {:ok, %{groups: [map()], next_cursor: binary() | nil}} | {:error, :invalid_cursor}
  defdelegate page(org, mission, viewer_id, opts), to: Cadence.Commanding.CommandGroupViews.Search

  @doc false
  # List rows for `groups`: the summary, awaiting_me, and a queued group's delivery progress.
  def rows(org, mission, groups, viewer_id) do
    delivery = delivery(org, mission, groups)

    Enum.map(groups, fn group ->
      group
      |> summary()
      |> Map.put(:awaiting_me, awaiting?(group, viewer_id))
      |> Map.merge(
        Map.get(delivery, group.command_group_id, %{progress: nil, finished: nil, expiry: nil})
      )
    end)
  end

  # Group state is the approval lifecycle only, so a delivered group still reads `queued`.
  # List rows of queued groups carry the same `progress` as the show plus `finished` (every
  # target at a final stage), so the list can say "delivered" without opening each group.
  # Other states get `nil`: their state already says how they ended. The counts come from one
  # SQL statement for the page's queued groups, whatever their members.
  defp delivery(org, mission, groups) do
    queued = Enum.filter(groups, &(&1.state == :queued))

    stats = MemberStages.progress(org, mission, queued)

    Map.new(queued, fn group ->
      {group.command_group_id, delivery_of(group, Map.fetch!(stats, group.command_group_id))}
    end)
  end

  # U75: how its expiry went, when it did.
  defp delivery_of(group, stats),
    do: %{
      progress: stats.progress,
      finished: stats.finished,
      expiry: Expiry.summary(group, stats)
    }

  @spec fetch_by_operation(binary(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def fetch_by_operation(org, mission, operation_id) do
    with {:ok, group} <- ControlCommandGroups.fetch_by_operation(org, mission, operation_id) do
      delivery = delivery(org, mission, [group])

      {:ok,
       group
       |> summary()
       |> Map.merge(
         Map.get(delivery, group.command_group_id, %{progress: nil, finished: nil, expiry: nil})
       )}
    end
  end

  @doc """
  Whether the mission has this group: one lookup by key, for a caller that only has to decide
  whether it may subscribe (the group channel's join; its first push reads the view).
  """
  @spec exists?(binary(), binary(), binary()) :: :ok | {:error, :command_group_not_found}
  def exists?(org, mission, id) do
    with {:ok, _group} <- ControlCommandGroups.fetch(org, mission, id), do: :ok
  end

  @doc """
  One group with the first page of its targets and the latest events (`Page.first/3`; the rest is
  `Page.targets/5` and `Page.events/3`). The summary comes from SQL counts and the pages from SQL,
  so the read costs the page, not the members; only the group-wide verifier and argument summaries
  read the members once.
  """
  @spec get(binary(), binary(), binary(), binary() | nil) ::
          {:ok, map()} | {:error, :command_group_not_found}
  def get(org, mission, id, viewer_id) do
    with {:ok, group} <- ControlCommandGroups.fetch(org, mission, id) do
      stats = org |> MemberStages.progress(mission, [group]) |> Map.fetch!(id)
      first = Page.first(org, mission, group)
      members = ControlCommandGroups.members(org, mission, id)
      revision_id = members |> List.first() |> then(&(&1 && &1.mission_model_revision_id))

      # The verifier groups and the resolved arguments both read each command's pinned basis: once.
      bases =
        Queue.resolve_request_bases(
          org,
          mission,
          Enum.reject(members, &(&1.lifecycle_state == :rejected))
        )

      {:ok,
       group
       |> summary()
       |> Map.merge(first)
       |> Map.merge(%{
         awaiting_me: awaiting?(group, viewer_id),
         catalog_revision: CommandCatalog.catalog_revision(org, mission, revision_id),
         group: group,
         progress: stats.progress,
         finished: stats.finished,
         expiry: Expiry.summary(group, stats),
         # U2: per stacked command, which targets share which verifiers (as Compose's preflight).
         verifier_groups: VerifierGroups.for_group(org, mission, group, members, bases),
         # U68 R1: where the server's values differ from what was entered.
         resolved_arguments: ResolvedArguments.for_group(org, mission, group, members, bases)
       })
       # #120 (ux U92 "Up front"): the GO refusal's own member test, from the rows loaded above.
       |> Map.merge(MemberCheck.read_fields(group, members))}
    end
  end

  @doc "The draft a group was submitted from (Compose clones it; review re-runs preflight on it)."
  @spec draft_of(CommandGroup.t()) :: map()
  def draft_of(%CommandGroup{} = group) do
    %{
      title: group.title,
      log_entry: group.log_entry,
      requested_approver_user_id: group.requested_approver_user_id,
      target_query: group.target_query,
      targets:
        Enum.map(
          group.targets,
          &%{spacecraft_id: &1["spacecraft_id"], source_endpoint_id: &1["source_endpoint_id"]}
        ),
      commands:
        group.commands
        |> Enum.sort_by(& &1["position"])
        |> Enum.map(
          &%{
            command_id: &1["command_id"],
            argument_values: &1["argument_values"] || %{},
            per_target: &1["per_target"] || %{}
          }
        ),
      not_before: parse_time(group.release["not_before"]),
      expires_at: parse_time(group.release["expires_at"]),
      priority: group.release["priority"] || 3
    }
  end

  defp parse_time(nil), do: nil
  defp parse_time(%DateTime{} = at), do: at

  defp parse_time(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> at
      _error -> nil
    end
  end

  @doc "Whether `viewer_id` may give this group its second GO."
  @spec awaiting?(CommandGroup.t(), binary() | nil) :: boolean()
  def awaiting?(%CommandGroup{} = group, viewer_id) do
    group.state == :approval_pending and is_binary(viewer_id) and
      group.requested_by["user_id"] != viewer_id and
      group.requested_approver_user_id in [nil, viewer_id]
  end

  defp summary(%CommandGroup{} = group) do
    %{
      id: group.command_group_id,
      state: group.state,
      title: group.title,
      requested_by: group.requested_by,
      requested_at: group.requested_at,
      requested_approver_user_id: group.requested_approver_user_id,
      member_count: group.member_count,
      target_count: length(group.targets),
      command_count: length(group.commands),
      second_go_required: group.policy["second_go_required"] == true,
      operation_id: group.operation_id,
      # U68: the Commands list tags High / Low (0..9, lower releases sooner in its lane).
      priority: (group.release || %{})["priority"]
    }
  end

  defp filter(groups, true, _mine, _viewer), do: Enum.filter(groups, & &1.awaiting_me)

  defp filter(groups, _awaiting, true, viewer),
    do: Enum.filter(groups, &(&1.requested_by["user_id"] == viewer))

  defp filter(groups, _awaiting, _mine, _viewer), do: groups
end
