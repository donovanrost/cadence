defmodule Cadence.Control.ActivationGenerations.Contracts.OperationalEventsTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Control.ActivationGenerations.Contracts.BindingSetActivation

  alias Cadence.Control.ActivationGenerations.Contracts.OperationalEvents, as: ActivationEvents

  test "builds a canonical binding-set activation envelope" do
    activated_at = DateTime.from_unix!(1_700_060_100, :second)

    activation =
      BindingSetActivation.new(%{
        activation_id: "activation-runtime-1",
        organization_id: "org-1",
        mission_id: "mission-1",
        generation: 7,
        binding_set_id: "runtime-basis",
        binding_set_version: 3,
        binding_set_content_sha256: String.duplicate("a", 64),
        activated_at: activated_at,
        metadata: %{"change_request" => "CR-17"}
      })

    event = ActivationEvents.from_binding_set_activation(activation)

    assert event.event_id == "operational_event:binding_set_activation:activation-runtime-1"
    assert event.organization_id == "org-1"
    assert event.mission_id == "mission-1"
    assert event.occurred_at == activated_at
    assert event.recorded_at == activated_at
    assert event.effective_at == activated_at
    assert event.category == :runtime
    assert event.kind == :binding_set_activated
    assert event.severity == :info
    assert event.actor == %{kind: :system}
    assert event.subject == %{kind: :binding_set, id: "runtime-basis"}

    assert event.causality == %{
             correlation_id: "runtime-basis",
             source_record_kind: :binding_set_activation,
             source_record_id: "activation-runtime-1"
           }

    assert event.payload == %{
             binding_set_id: "runtime-basis",
             binding_set_version: 3,
             activation_id: "activation-runtime-1",
             generation: 7,
             binding_set_content_sha256: String.duplicate("a", 64)
           }

    assert event.current == event.payload
    assert event.metadata == %{"change_request" => "CR-17"}
  end
end
