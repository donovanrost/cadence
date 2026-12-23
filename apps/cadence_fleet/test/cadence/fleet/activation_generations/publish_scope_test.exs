defmodule Cadence.Fleet.ActivationGenerations.PublishScopeTest do
  @moduledoc """
  R79 (QA-6401): an activation says it is about no group (`:ungrouped`, the mission topic only), so
  it wakes the mission channel and no command-group channel. Correct only while no group view
  reads the active generation (DEC-R79-2).
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.ActivationGenerations.Contracts.BindingSetActivation
  alias Cadence.Platform.ScopedReadUpdates

  test "publishing an activation names no group" do
    :ok = ScopedReadUpdates.subscribe(:commanding_changed, "org-r79", "mission-r79")

    activation = %BindingSetActivation{
      activation_id: "act-r79",
      organization_id: "org-r79",
      mission_id: "mission-r79",
      generation: 1,
      binding_set_id: "bs",
      binding_set_version: 1,
      activated_at: DateTime.utc_now(),
      metadata: %{}
    }

    assert :ok = ActivationGenerations.publish_activation(activation)

    assert_received {:commanding_changed, "org-r79", "mission-r79", :ungrouped}
    refute_received {:commanding_changed, _org, _mission, :all}
  end
end
