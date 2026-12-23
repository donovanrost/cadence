defmodule Cadence.Commanding.CommandGroupViews.YourGo do
  @moduledoc """
  The phone's "Your GO" (Mobile.md §3, QA-11701): the oldest request awaiting the viewer's GO that
  targets one spacecraft, composed with what the block shows, in one read: the request as
  `CommandGroupViews.get/4` reads it, its re-check (`CommandPreflight.review/3`) and its HOLD
  acknowledgements (`Rows.events/3`), oldest first. `nil` when nothing awaits the viewer on that
  craft. The sections are the reads the console made one after another (list, group, re-check,
  events), so the screen waits for one answer, not two round trips.
  """

  alias Cadence.Commanding.CommandGroups, as: ControlCommandGroups
  alias Cadence.Commanding.CommandGroupViews
  alias Cadence.Commanding.CommandGroupViews.{Rows, Search}
  alias Cadence.Commanding.CommandPreflight

  @type t :: %{view: map(), review: map(), holds: [map()]}

  @spec for_spacecraft(binary(), binary(), binary() | nil, binary()) ::
          {:ok, t() | nil} | {:error, term()}
  def for_spacecraft(org, mission, viewer_id, spacecraft_id) do
    with {:ok, %{groups: groups}} <-
           Search.page(org, mission, viewer_id,
             tab: :awaiting,
             target: spacecraft_id,
             limit: 1
           ) do
      case groups do
        [] -> {:ok, nil}
        [%{id: id}] -> compose(org, mission, viewer_id, id)
      end
    end
  end

  defp compose(org, mission, viewer_id, id) do
    with {:ok, group} <- ControlCommandGroups.fetch(org, mission, id),
         {:ok, view} <- CommandGroupViews.get(org, mission, id, viewer_id),
         {:ok, review} <- CommandPreflight.review(org, mission, group) do
      holds = Rows.events(mission, id, kinds: ["hold_acknowledged"])
      {:ok, %{view: view, review: review, holds: holds}}
    end
  end
end
