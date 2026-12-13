defmodule Cadence.TestSupport.MissionModelBuilders do
  @moduledoc """
  Mission Models built in memory, with no database and no layer: a compiled empty model, and the
  command id of a compiled model by name. The persisting fixtures (`Cadence.MissionModelFixtures`)
  need Control, Management and Reads; tests that only need a model value use this.
  """

  alias Cadence.Catalog.MissionModel.{Compiler, Layer}

  def command_id!(model, name), do: Map.fetch!(model.commands_by_name, name)

  def compile_empty_model(mission_id, organization_id \\ nil) do
    Layer.new(%{
      organization_id: organization_id,
      mission_id: mission_id,
      name: "Minimal native Mission Model",
      declarations: [%{kind: :space_system, qualified_name: "/"}]
    })
    |> then(&Compiler.compile([&1]))
  end
end
