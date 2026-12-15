defmodule Cadence.Control.Commanding.ActivationParticipantTest do
  @moduledoc """
  Commanding's activation participant, on deltas that name no spacecraft with commands to read
  (the apply, preview and cancellation paths with commands are covered by the change-set, switch
  and catalog generation tests).
  """
  use Cadence.UnitCase, async: true

  alias Cadence.Control.Commanding.ActivationParticipant
  alias Cadence.Management.ActivationParticipants.Contracts.FleetDelta

  defp change(reasons, endpoints \\ []) do
    %{
      spacecraft_id: "sc",
      display_name: "Sc",
      scid: 1,
      source_endpoint_ids: endpoints,
      before: %{},
      after: %{},
      reasons: reasons
    }
  end

  test "it contributes no kinds and is registered as :commanding" do
    assert ActivationParticipant.key() == :commanding
    assert ActivationParticipant.config_kinds() == []
  end

  test "a delta with nothing commanding reads holds nothing, in either mode" do
    delta = %FleetDelta{spacecraft: [change([:telemetry_on])]}

    assert %{holds: [], refusals: []} = ActivationParticipant.assess("o", "m", delta)

    assert %{holds: [], refusals: []} =
             ActivationParticipant.assess("o", "m", FleetDelta.for_apply(delta))
  end

  test "a changed spacecraft without endpoints has nothing in flight and nothing to cancel" do
    delta =
      FleetDelta.for_apply(%FleetDelta{spacecraft: [change([:catalog_changed, :commanding_off])]})

    assert %{refusals: []} = ActivationParticipant.assess("o", "m", delta)

    assert {:ok, %{canceled_request_ids: []}} =
             ActivationParticipant.on_apply(:before_activation, "o", "m", delta, %{
               set: %{change_set_id: "cs"}
             })

    assert :ok = ActivationParticipant.on_apply(:configurations_compiled, "o", "m", delta, %{})
  end

  test "it announces only after the kinds, and only what was canceled" do
    assert :ok =
             ActivationParticipant.after_activation("o", "m", %{stage: :committed, outputs: %{}})

    assert :ok =
             ActivationParticipant.after_activation("o", "m", %{
               stage: :announced,
               outputs: %{commanding: %{canceled_request_ids: []}}
             })
  end
end
