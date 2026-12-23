defmodule Cadence.Capability.Dispatch.BindingSetHashBasisTest do
  @moduledoc """
  R147: a packet definition repeated across a set is found again by its id and version, not by
  hashing the whole term. The digest must be the one the inline encoding gives: every stored hash
  verifies unchanged, and a different packet that shares an id and version is never taken for the
  first.
  """
  use ExUnit.Case, async: true

  alias Cadence.Boundary.ContentBasis
  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Telemetry.{FieldDefinition, PacketDefinition}

  @mission "mission-basis"

  defp packet(id, version, fields) do
    PacketDefinition.new(%{
      mission_id: @mission,
      packet_definition_id: id,
      version: version,
      packet_name: id,
      apid: 42,
      fields:
        for(
          f <- 1..fields,
          do: %{
            field_id: "field-#{f}",
            name: "field-#{f}",
            offset_bits: f * 16,
            size_bits: 16,
            data_type: :uint
          }
        )
    })
  end

  defp rule(n, packet) do
    BindingRule.new(%{
      binding_rule_id: "rule-#{n}",
      priority: 100,
      handler_key: :definition_bound_telemetry,
      packet_kind: :space_packet,
      apid: 42,
      handler_configuration: packet
    })
  end

  defp set(packets) do
    BindingSet.new(%{
      mission_id: @mission,
      binding_set_id: "basis",
      version: 1,
      rules: packets |> Enum.with_index(1) |> Enum.map(fn {p, n} -> rule(n, p) end)
    })
  end

  defp inline(%module{} = value) do
    value
    |> ContentBasis.project(Map.fetch!(BindingSet.basis_struct_fields(), module))
    |> inline()
  end

  defp inline(%{} = map), do: Map.new(map, fn {k, v} -> {k, inline(v)} end)
  defp inline(list) when is_list(list), do: Enum.map(list, &inline/1)
  defp inline(other), do: other

  # The hash as it was before R147: every struct projected, every packet definition inline.
  defp inline_digest(%BindingSet{} = set) do
    inline(set) |> Map.to_list() |> then(&ContentBasis.digest("binding_set", 1, &1))
  end

  test "repeats, other versions and a different packet under one id and version hash as inline" do
    a = packet("hk-1", 1, 30)
    a2 = packet("hk-1", 2, 30)
    other = packet("hk-1", 1, 31)
    sets = [set([a, a, a]), set([a, a2, a]), set([a, other, a, other]), set([other, a, a])]

    for s <- sets do
      assert BindingSet.content_sha256(s) == inline_digest(s)
    end
  end

  test "a packet that differs only in its content is not taken for the remembered one" do
    a = packet("hk-1", 1, 30)
    other = %{a | packet_name: "renamed"}

    refute BindingSet.content_sha256(set([a, a])) == BindingSet.content_sha256(set([a, other]))
    assert BindingSet.content_sha256(set([a, other])) == inline_digest(set([a, other]))
  end

  test "the field definitions stay out of the key" do
    a = packet("hk-1", 1, 3)
    [%FieldDefinition{} = first | rest] = a.fields
    changed = %{a | fields: [%FieldDefinition{first | size_bits: 8} | rest]}
    assert BindingSet.content_sha256(set([a, changed])) == inline_digest(set([a, changed]))
    refute BindingSet.content_sha256(set([a, a])) == BindingSet.content_sha256(set([a, changed]))
  end
end
