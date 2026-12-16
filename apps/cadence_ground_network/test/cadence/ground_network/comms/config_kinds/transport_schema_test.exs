defmodule Cadence.GroundNetwork.Comms.ConfigKinds.TransportSchemaTest do
  @moduledoc "The transport kind's console form and its wording of a changed listener choice."
  use Cadence.UnitCase, async: true

  alias Cadence.GroundNetwork.Comms.ConfigKinds.TransportSchema
  alias Cadence.GroundNetwork.Comms.Contracts.ListenerChoice

  test "the form is the name, the kind, the kind's configuration and the listener choice" do
    assert {:ok, fields} = TransportSchema.fields("o", "m")
    paths = Enum.map(fields, & &1.path)

    assert ["display_name", "transport_kind" | _] = paths
    assert ListenerChoice.path() == List.last(paths)
    assert Enum.any?(paths, &String.starts_with?(&1, "configuration."))
  end

  test "a changed listener choice is worded, and a switch to connect says it resets" do
    path = ListenerChoice.path()

    fields = [
      %{path: path, before: "shared", after: nil},
      %{path: "configuration.mode", before: "listen", after: "connect"}
    ]

    assert [listener, other] = TransportSchema.label(%{kind: "transport", op: :update}, fields)
    assert is_binary(listener.before_label)
    assert is_binary(listener.after_label)
    assert listener.note == ListenerChoice.reset_reason()
    assert other == Enum.at(fields, 1)
  end

  test "another kind's fields are left as they are" do
    fields = [%{path: "display_name"}]
    assert TransportSchema.label(%{kind: "ground_station"}, fields) == fields
  end
end
