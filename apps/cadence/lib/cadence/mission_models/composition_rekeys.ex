defmodule Cadence.MissionModels.CompositionRekeys do
  @moduledoc "Qualified identity changes for a catalog moved between two mounts."

  alias Cadence.Catalog.MissionModel.Mount

  @kinds ~w(parameter container command algorithm monitoring_policy parameter_type command_argument_type unit)

  def kinds, do: @kinds

  def identities(layer, from, to) do
    layer.declarations
    |> Enum.filter(&(Atom.to_string(&1.kind) in @kinds))
    |> Enum.sort_by(&{&1.qualified_name, Atom.to_string(&1.kind), &1.semantic_id})
    |> Enum.map(&identity(Atom.to_string(&1.kind), &1.qualified_name, from, to))
  end

  def identity(kind, name, from, to) do
    %{
      kind: wire_kind(kind),
      from_name: Mount.qualified_name_at(name, from),
      to_name: Mount.qualified_name_at(name, to)
    }
  end

  defp wire_kind("command_argument_type"), do: "command_type"
  defp wire_kind(kind), do: kind
end
