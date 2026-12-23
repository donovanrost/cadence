defmodule CadenceWeb.Scaling.ChangeSetBoundScalingTest do
  @moduledoc """
  QA-12701 (R130): the bound check on a stage (one aggregate over the set's ops) and on a rollback
  (one aggregate over the revisions' entry counts) cost the same however many craft the mission has.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Fleet.ChangeSets.Ledger
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @who %{"kind" => "user", "id" => "user-1", "name" => "Mira K."}

  setup_all do
    %{fleet: Scaling.worlds(&seeded(ScalingWorlds.mission(spacecraft: &1)), sizes: {12, 40})}
  end

  test "POST /config/stage scales with spacecraft", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "POST /config/stage", quantity: :spacecraft],
      fn world ->
        post(world.conn, world.base <> "/config/stage", %{
          "summary" => "Rename",
          "ops" => ops(world)
        })
      end
    )
  end

  test "GET /config/rollback scales with spacecraft", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "GET /config/rollback", quantity: :spacecraft],
      fn world -> get(world.conn, world.base <> "/config/rollback?to=1") end
    )
  end

  defp ops(world) do
    for craft <- Enum.take(world.spacecraft, 3) do
      %{
        "kind" => "spacecraft",
        "action" => "update",
        "entity_id" => craft.spacecraft_id,
        "changes" => [%{"path" => "display_name", "value" => craft.display_name <> " B"}]
      }
    end
  end

  # One applied revision after the baseline, so a rollback to r1 has something to count.
  defp seeded(world) do
    org = world.org.organization_id
    mission = world.mission.mission_id
    Ledger.ensure_head(org, mission)

    entries =
      for craft <- Enum.take(world.spacecraft, 3),
          do: %{
            kind: "spacecraft",
            entity_id: craft.spacecraft_id,
            op: :update,
            previous: nil,
            proposed: nil
          }

    attrs = %{
      kind: "change_set",
      applied_by: @who,
      submitted_by: @who,
      applied_at: DateTime.utc_now(),
      reason: "Seed",
      summary: "Seed"
    }

    Repo.transaction(fn ->
      {:ok, _} = Ledger.record(Ledger.lock_head(org, mission), attrs, entries)
    end)

    world
  end
end
