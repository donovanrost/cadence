# planes:home root
defmodule Cadence.Platform.OperationalEvents.Contracts.RegistryTest do
  use ExUnit.Case, async: true

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.OperationalEvents.Contracts.Registry

  defmodule FirstVocabulary do
    @moduledoc false
    @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

    @impl true
    def kinds, do: [%{kind: :registry_test_kind, retention: :kept}]
  end

  defmodule SecondVocabulary do
    @moduledoc false
    @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

    @impl true
    def kinds, do: [%{kind: :registry_test_kind, retention: :kept}]
  end

  test "decodes persisted event kinds without producer module load order" do
    for kind <- [
          "source_health_degraded",
          "transport_initialized",
          "provider_audit_recorded"
        ] do
      event =
        Event.new(%{
          "event_id" => "operational-event-kind-#{kind}",
          "mission_id" => "mission-1",
          "occurred_at" => ~U[2026-08-02 12:00:00Z],
          "category" => "runtime",
          "kind" => kind
        })

      assert Atom.to_string(event.kind) == kind
    end
  end

  test "rejects event kinds outside the registered vocabularies" do
    assert_raise ArgumentError, ~s(unsupported kind: "unregistered_operational_event_kind"), fn ->
      Event.new(%{
        "event_id" => "operational-event-kind-unknown",
        "mission_id" => "mission-1",
        "occurred_at" => ~U[2026-08-02 12:00:00Z],
        "category" => "runtime",
        "kind" => "unregistered_operational_event_kind"
      })
    end
  end

  test "rejects a subject kind and a source record kind no vocabulary declares" do
    base = %{
      "event_id" => "operational-event-subject-unknown",
      "mission_id" => "mission-1",
      "occurred_at" => ~U[2026-08-02 12:00:00Z],
      "category" => "runtime",
      "kind" => "binding_set_activated"
    }

    assert_raise ArgumentError, ~r/unsupported subject_kind/, fn ->
      Event.new(Map.put(base, "subject", %{"kind" => "not_a_subject", "id" => "x"}))
    end

    assert_raise ArgumentError, ~r/unsupported source_record_kind/, fn ->
      Event.new(Map.put(base, "causality", %{"source_record_kind" => "not_a_record"}))
    end
  end

  test "a kind declared by two vocabularies is refused" do
    assert_raise ArgumentError, ~r/registered twice: :registry_test_kind/, fn ->
      Registry.snapshot([FirstVocabulary, SecondVocabulary])
    end
  end

  test "a snapshot merges the vocabularies it is given" do
    snapshot = Registry.snapshot([FirstVocabulary])

    assert Registry.kind!(snapshot, "registry_test_kind") == :registry_test_kind
    assert snapshot.retention == %{registry_test_kind: :kept}
    assert snapshot.classes == []

    assert_raise ArgumentError, fn -> Registry.kind!(snapshot, "binding_set_activated") end
  end
end
