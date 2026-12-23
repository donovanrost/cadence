defmodule Cadence.Capability.Dispatch.BindingSetHashCostTest do
  @moduledoc """
  QA-14001: the binding set's content hash is computed on every approve, apply and read that
  admits a set, over 5,000 instances at 500 craft (3.3 s, then 6.6 s at 1,000 under one
  transaction). A set repeats one packet definition across its instances, so each repeat must be
  recognised, not encoded again: the work (reductions, which do not depend on the machine's load)
  follows the number of instances. Recognising a repeat still reads the term once, so a 30 times
  larger packet costs under 4 times the reductions (it was 17 times when each repeat was encoded).
  """
  use ExUnit.Case, async: true

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Telemetry.PacketDefinition

  @mission "mission-hash-cost"

  defp binding_set(rules, fields) do
    packet = packet(fields)

    BindingSet.new(%{
      mission_id: @mission,
      binding_set_id: "hash-cost",
      version: 1,
      rules: for(n <- 1..rules, do: rule(n, packet))
    })
  end

  # Every rule's packet definition is the same, as the instances of one model are.
  defp packet(fields) do
    PacketDefinition.new(%{
      mission_id: @mission,
      packet_definition_id: "hk-42",
      packet_name: "HK42",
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

  defp reductions(set) do
    {:reductions, before} = Process.info(self(), :reductions)
    sha = BindingSet.content_sha256(set)
    {:reductions, finish} = Process.info(self(), :reductions)
    {sha, finish - before}
  end

  test "the hash does not follow the size of the packet definition the instances share" do
    {_sha, small} = reductions(binding_set(200, 4))
    {_sha, large} = reductions(binding_set(200, 120))

    assert large < small * 4,
           "hashing 200 instances took #{small} reductions with a 4-field packet and #{large} " <>
             "with a 120-field one: each instance is encoded again"
  end

  test "the hash grows with the number of instances, not faster" do
    {_sha, few} = reductions(binding_set(100, 40))
    {_sha, many} = reductions(binding_set(1_000, 40))

    assert many < few * 12,
           "hashing 100 instances took #{few} reductions and 1,000 took #{many}: not linear"
  end

  test "equal sets hash equal, and a changed field changes the hash" do
    {one, _} = reductions(binding_set(50, 8))
    {two, _} = reductions(binding_set(50, 8))
    {other, _} = reductions(binding_set(50, 9))

    assert one == two
    refute one == other
  end
end
