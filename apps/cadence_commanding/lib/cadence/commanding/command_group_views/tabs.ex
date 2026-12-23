defmodule Cadence.Commanding.CommandGroupViews.Tabs do
  @moduledoc """
  The Commands tabs, decided by the server (R55, QA-2414): which group is in which tab, and how
  many groups each tab holds. The console shows these counts and asks for a tab's page, so
  "Nothing awaits your GO" is said from a count, not from the pages loaded so far.

    * `awaiting`: waiting for a second GO that `viewer_id` may give (`CommandGroups.awaiting?/2`).
      Oldest first, so nobody waits longest; every other tab is newest first.
    * `pending`: waiting for a second GO (a superset of `awaiting`).
    * `queued`: GO given and a target not yet at a final stage (`MemberStages.unfinished_groups/2`).
    * `closed`: rejected, sent back or aborted, or GO given and every target at a final stage.

  A group's `finished` flag in the list row is the same fact as its tab (`progress`'s `finished`),
  held to it by `tabs_test.exs`, which counts over every group of a mixed mission.
  """

  import Ecto.Query

  alias Cadence.Commanding.CommandGroupViews.MemberStages
  alias Cadence.Commanding.Queue.Groups.CommandGroupRow
  alias Cadence.Platform.Repo

  @tabs ~w(awaiting pending queued closed)a
  @ended ~w(rejected sent_back aborted)

  @type tab :: :awaiting | :pending | :queued | :closed

  @doc "The tabs, in the order the console shows them."
  @spec tabs() :: [tab()]
  def tabs, do: @tabs

  @doc "A tab named by the wire, or `:error`."
  @spec parse(term()) :: {:ok, tab()} | :error
  def parse(name) when is_binary(name) do
    case Enum.find(@tabs, &(Atom.to_string(&1) == name)) do
      nil -> :error
      tab -> {:ok, tab}
    end
  end

  def parse(_name), do: :error

  @doc "The sort direction of a tab's list: the GO queue oldest first, the rest newest first."
  @spec order(tab() | nil) :: :asc | :desc
  def order(:awaiting), do: :asc
  def order(_tab), do: :desc

  @doc """
  The condition that puts a group in `tab` for `viewer_id`. `unfinished` is
  `MemberStages.unfinished_groups/2`; the tabs that don't need it don't read it.
  """
  @spec membership(tab(), binary() | nil, [binary()]) :: Ecto.Query.dynamic_expr()
  def membership(:awaiting, viewer_id, _unfinished), do: awaiting(viewer_id)

  def membership(:pending, _viewer_id, _unfinished),
    do: dynamic([g], g.state == "approval_pending")

  def membership(:queued, _viewer_id, unfinished),
    do: dynamic([g], g.state == "queued" and g.command_group_id in ^unfinished)

  def membership(:closed, _viewer_id, unfinished),
    do:
      dynamic(
        [g],
        g.state in ^@ended or (g.state == "queued" and g.command_group_id not in ^unfinished)
      )

  @doc """
  `CommandGroups.awaiting?/2` in SQL: pending, not requested by the viewer, and the viewer is the
  named approver or none was named.
  """
  @spec awaiting(binary() | nil) :: Ecto.Query.dynamic_expr()
  def awaiting(viewer_id) when is_binary(viewer_id) do
    dynamic(
      [g],
      g.state == "approval_pending" and
        fragment("COALESCE(?->'value'->>'user_id', '')", g.requested_by_document) != ^viewer_id and
        (is_nil(g.requested_approver_user_id) or g.requested_approver_user_id == ^viewer_id)
    )
  end

  def awaiting(_no_viewer), do: dynamic(false)

  @doc """
  How many groups of the mission are in each tab for `viewer_id`, whatever page the console has
  loaded: one count per tab over the mission's groups (index `(mission_id, state)`), and one read
  of its open requests.
  """
  @spec counts(binary(), binary(), binary() | nil) :: %{tab() => non_neg_integer()}
  def counts(org, mission, viewer_id) do
    unfinished = MemberStages.unfinished_groups(org, mission)

    mission_groups =
      where(CommandGroupRow, [g], g.organization_id == ^org and g.mission_id == ^mission)

    Map.new(@tabs, fn tab ->
      {tab,
       mission_groups
       |> where(^membership(tab, viewer_id, unfinished))
       |> Repo.aggregate(:count)}
    end)
  end
end
