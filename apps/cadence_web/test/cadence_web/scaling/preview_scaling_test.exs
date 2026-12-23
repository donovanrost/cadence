defmodule CadenceWeb.Scaling.PreviewScalingTest do
  @moduledoc """
  A preview or a readiness check answers about the few craft it names, so what it reads must not
  grow with the fleet (R78: QA-2005 review step, QA-2113, QA-4201, QA-4202).
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Fleet.ConfigLabels
  alias Cadence.GroundNetwork.Comms.FramingDrift
  alias CadenceWeb.ScalingPreviewWorlds

  setup_all do
    %{
      fleet: Scaling.worlds(&ScalingPreviewWorlds.preview(spacecraft: &1), sizes: {12, 40}),
      configured:
        Scaling.worlds(&ScalingPreviewWorlds.preview(spacecraft: &1, configured: &1),
          sizes: {12, 40}
        ),
      items:
        Scaling.worlds(&ScalingPreviewWorlds.preview(spacecraft: 12, items: &1), sizes: {1, 8})
    }
  end

  test "POST /config/preview of a 3-craft change scales with spacecraft", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "POST /config/preview", quantity: :spacecraft],
      &preview(&1)
    )
  end

  test "GET /readiness scales with configured spacecraft", ctx do
    Scaling.assert_scales(
      ctx.configured,
      [endpoint: "GET /readiness", quantity: :configured_spacecraft],
      fn world -> get(world.conn, world.base <> "/readiness") end
    )
  end

  # QA-4202: the framing hold asks about the craft a change touches, not the roster.
  test "FramingDrift.unverified scales with the craft it is asked about, not the fleet", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "FramingDrift.unverified", quantity: :spacecraft],
      fn world ->
        ids = world.spacecraft |> Enum.take(3) |> Enum.map(& &1.spacecraft_id)

        Scaling.block(fn ->
          FramingDrift.unverified(world.org.organization_id, world.mission.mission_id, ids)
        end)
      end
    )
  end

  # QA-2113: each conflict item that names craft is labelled with the first few by name.
  test "labelling a preview scales with its conflict items", ctx do
    Scaling.assert_scales(
      ctx.items,
      [endpoint: "ConfigLabels.preview", quantity: :items, class: :output],
      fn world ->
        Scaling.block(fn ->
          ConfigLabels.preview(
            world.org.organization_id,
            world.mission.mission_id,
            ScalingPreviewWorlds.conflicts(world)
          )
        end)
      end
    )
  end

  defp preview(world) do
    post(world.conn, world.base <> "/config/preview", %{"ops" => ScalingPreviewWorlds.ops(world)})
  end
end
