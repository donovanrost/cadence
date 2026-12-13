# planes:home root
defmodule Cadence.Platform.OperationalEvents.Contracts.EventTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Platform.OperationalEvents.Contracts.Event

  test "normalizes only known envelope fields when given string-keyed documents" do
    event =
      Event.new(%{
        "event_id" => "operational-event-string-doc",
        "organization_id" => "org-1",
        "mission_id" => "mission-1",
        "occurred_at" => DateTime.from_unix!(1_700_060_100, :second),
        "category" => "runtime",
        "kind" => "binding_set_activated",
        "actor" => %{"kind" => "system"},
        "subject" => %{"kind" => "binding_set", "id" => "runtime-basis"},
        "causality" => %{
          "source_record_kind" => "binding_set_activation",
          "source_record_id" => "activation-runtime-1"
        },
        "payload" => %{"arbitrary_payload_key" => "kept"},
        "metadata" => %{"operator supplied key" => "kept"}
      })

    assert event.actor == %{kind: :system}
    assert event.subject == %{kind: :binding_set, id: "runtime-basis"}

    assert event.causality == %{
             source_record_kind: :binding_set_activation,
             source_record_id: "activation-runtime-1"
           }

    assert event.payload == %{"arbitrary_payload_key" => "kept"}
    assert event.metadata == %{"operator supplied key" => "kept"}
  end
end
