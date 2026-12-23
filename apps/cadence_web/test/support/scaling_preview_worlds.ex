defmodule CadenceWeb.ScalingPreviewWorlds do
  @moduledoc """
  The worlds the preview and readiness scaling tests measure (R78): a mission of `spacecraft`
  craft (`ScalingWorlds.mission/1`), of which `configured` have a saved configuration naming a
  catalog revision, each pinned to one profile that sets another catalog.
  """

  alias Cadence.Fleet.SpacecraftAssignments
  alias CadenceWeb.ScalingWorlds

  @doc "A world of `opts[:spacecraft]` craft, `opts[:configured]` of them with a saved catalog."
  @spec preview(keyword()) :: map()
  def preview(opts) do
    world = ScalingWorlds.mission(spacecraft: Keyword.fetch!(opts, :spacecraft))
    configure(world, Keyword.get(opts, :configured, 0))
    Map.put(world, :items, Keyword.get(opts, :items, 0))
  end

  @doc "A preview with one conflicts check of `world.items` items, each naming the same few craft."
  @spec conflicts(map()) :: map()
  def conflicts(world) do
    ids = Enum.map(world.spacecraft, & &1.spacecraft_id)

    items =
      for i <- 1..world.items//1 do
        %{reason: :scaling, entity_id: "item-#{i}", spacecraft_ids: Enum.take(ids, 3 + rem(i, 5))}
      end

    %{checks: [%{key: "conflicts", verdict: "no_go", items: items}], diffs: []}
  end

  @doc "A preview's ops: one display-name edit on each of the first three craft."
  @spec ops(map()) :: [map()]
  def ops(world) do
    for craft <- Enum.take(world.spacecraft, 3) do
      %{
        "kind" => "spacecraft",
        "action" => "update",
        "entity_id" => craft.spacecraft_id,
        "changes" => [%{"path" => "display_name", "value" => craft.display_name <> " B"}]
      }
    end
  end

  defp configure(_world, 0), do: :ok

  defp configure(world, count) do
    rows =
      for craft <- Enum.take(world.spacecraft, count) do
        row =
          SpacecraftAssignments.new(
            world.mission,
            craft.spacecraft_id,
            1,
            %{"catalog_revision_id" => "rev-a"},
            "scaling",
            %{}
          )

        %{row | application_basis: "basis"}
      end

    SpacecraftAssignments.append(rows)
  end
end
