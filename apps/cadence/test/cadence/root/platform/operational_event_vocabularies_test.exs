# planes:home root
defmodule Cadence.Platform.OperationalEvents.VocabulariesTest do
  @moduledoc """
  The composition of the event store's registry: every plane module that implements
  `Contracts.Vocabulary` is listed under `config :cadence_platform, :operational_event_vocabularies`, every
  declared kind names a retention class that some vocabulary declares (or `:kept`), and every
  kind is registered once.
  """
  use ExUnit.Case, async: true

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  test "every vocabulary implementation is listed in the config" do
    # Every app that holds vocabularies: the area apps, Management, Data, Control and this app.
    implementations =
      [
        :cadence_mission_runtime,
        :cadence_models,
        :cadence_fleet,
        :cadence_data_connections,
        :cadence_ground_network,
        :cadence_contacts,
        :cadence_telemetry,
        :cadence_commanding,
        :cadence_workspace,
        :cadence_management,
        :cadence_data,
        :cadence_control,
        :cadence
      ]
      |> Enum.flat_map(&Application.spec(&1, :modules))
      |> Enum.filter(fn module ->
        Code.ensure_loaded?(module) and
          Vocabulary in Keyword.get(module.module_info(:attributes), :behaviour, [])
      end)
      |> Enum.reject(&(&1 |> Atom.to_string() |> String.contains?("Test")))
      |> Enum.sort()

    assert implementations -- OperationalEvents.vocabularies() == []
    assert OperationalEvents.vocabularies() -- implementations == []
  end

  test "every kind is registered once and names a declared retention class or :kept" do
    snapshot = OperationalEvents.snapshot()
    classes = MapSet.new(snapshot.classes, & &1.name)

    assert length(snapshot.kind_names) == length(Enum.uniq(snapshot.kind_names))
    assert length(snapshot.kind_names) > 60

    for {kind, retention} <- snapshot.retention do
      assert retention == :kept or MapSet.member?(classes, retention),
             "#{kind} names retention class #{inspect(retention)}, which no vocabulary declares"
    end
  end
end
