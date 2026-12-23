defmodule CadenceWeb.Scaling.FleetAttentionScalingTest do
  @moduledoc """
  R44 (QA-2102, QA-2105, QA-2107): the fleet's queue sources read what they raise, not the fleet
  or the mission's history. The world has three craft on a withdrawn revision, an open apply
  failure, and a change set staged for more than 24 hours; the rest of the fleet (4 vs 40
  spacecraft) or of the history (4 vs 40 executions and staged changes) is what must not cost.

  The sources are measured as calls (`Scaling.block/1`): the action queue as a whole is
  `AttentionScalingTest`'s, with the other areas' sources.
  """
  use CadenceWeb.ScalingCase, async: false

  alias Cadence.Attention.Issues.Contracts.Query
  alias Cadence.Fleet.ActivationApplyAttention
  alias Cadence.Fleet.ChangeSetViewer.QueueSource
  alias Cadence.Fleet.ModelPromotion.WithdrawnPins
  alias Cadence.Fleet.WithdrawnApprovalAttention
  alias CadenceWeb.ScalingFleetWorlds

  setup_all do
    %{
      spacecraft: Scaling.worlds(&ScalingFleetWorlds.staging(spacecraft: &1)),
      history: Scaling.worlds(&ScalingFleetWorlds.staging(spacecraft: 4, history: &1))
    }
  end

  for quantity <- [:spacecraft, :history] do
    test "the withdrawn pins name their craft whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "WithdrawnPins.affected", quantity: unquote(quantity)],
        fn world ->
          org = world.org.organization_id
          mission = world.mission.mission_id
          revision = world.withdrawn_revision

          Scaling.block(fn ->
            assert %{^revision => ids} = WithdrawnPins.affected(org, mission)
            assert Enum.sort(ids) == Enum.sort(world.withdrawn_ids)
          end)
        end
      )
    end

    test "the withdrawn-approval source costs its open items whatever the #{quantity}", ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "WithdrawnApprovalAttention", quantity: unquote(quantity)],
        fn world ->
          org = world.org.organization_id
          mission = world.mission.mission_id

          Scaling.block(fn ->
            assert length(WithdrawnApprovalAttention.items(org, mission)) == 3
            assert %{open: 3} = WithdrawnApprovalAttention.counts(org, mission)
          end)
        end
      )
    end

    test "the apply source reads its open failure, not the executions, whatever the #{quantity}",
         ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "ActivationApplyAttention", quantity: unquote(quantity)],
        fn world ->
          org = world.org.organization_id
          mission = world.mission.mission_id
          since = DateTime.add(DateTime.utc_now(), -60)

          Scaling.block(fn ->
            assert [%{conflict: "apply_failed"}] = ActivationApplyAttention.items(org, mission)
            assert %{open: 1} = ActivationApplyAttention.counts(org, mission)
            ActivationApplyAttention.resolved_since(org, mission, since)
          end)
        end
      )
    end

    test "the staged change set's 24 h check asks for its summary whatever the #{quantity}",
         ctx do
      Scaling.assert_scales(
        ctx[unquote(quantity)],
        [endpoint: "ChangeSetViewer.QueueSource", quantity: unquote(quantity)],
        fn world ->
          query = Query.new(world.scope, world.mission.mission_id, DateTime.utc_now())

          Scaling.block(fn ->
            assert [%{kind: :change_set_stale}] = QueueSource.issues(query)
          end)
        end
      )
    end
  end
end
