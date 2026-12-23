defmodule Cadence.Fleet.BindingSetHashTest do
  @moduledoc """
  QA-14501: one request reads, plans, checks and records the same binding set in several steps, and
  each step hashed the whole set again (0.3 to 0.6 s at 5,000 instances, six times in a review).
  Inside `BindingSetHash.scoped/1` a set exactly equal to one already hashed costs a lookup; a
  different set is hashed; nothing outlives the call. The work is counted in reductions, which do
  not depend on the machine's load.
  """
  use ExUnit.Case, async: true

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Fleet.BindingSetHash
  alias Cadence.Telemetry.PacketDefinition

  defp binding_set(rules, apid) do
    packet =
      PacketDefinition.new(%{
        mission_id: "m",
        packet_definition_id: "hk-#{apid}",
        packet_name: "HK#{apid}",
        apid: apid,
        fields:
          for(
            f <- 1..20,
            do: %{
              field_id: "f#{f}",
              name: "f#{f}",
              offset_bits: f * 16,
              size_bits: 16,
              data_type: :uint
            }
          )
      })

    BindingSet.new(%{
      mission_id: "m",
      binding_set_id: "memo",
      version: 1,
      rules:
        for n <- 1..rules do
          BindingRule.new(%{
            binding_rule_id: "rule-#{n}",
            priority: 100,
            handler_key: :definition_bound_telemetry,
            packet_kind: :space_packet,
            apid: apid,
            handler_configuration: packet
          })
        end
    })
  end

  defp cost(fun) do
    {:reductions, before} = Process.info(self(), :reductions)
    result = fun.()
    {:reductions, finish} = Process.info(self(), :reductions)
    {result, finish - before}
  end

  test "a set hashed again in the same call is recognised, not hashed again" do
    set = binding_set(300, 42)
    equal = binding_set(300, 42)
    {sha, once} = cost(fn -> BindingSetHash.content_sha256(set) end)

    {{first, second, third}, scoped} =
      cost(fn ->
        BindingSetHash.scoped(fn ->
          {BindingSetHash.content_sha256(set), BindingSetHash.content_sha256(equal),
           BindingSetHash.content_sha256(set)}
        end)
      end)

    assert [first, second, third] == [sha, sha, sha]
    assert sha == BindingSet.content_sha256(set)

    assert scoped < once * 1.5,
           "three hashes of one set took #{scoped} reductions, one took #{once}"
  end

  test "a different set is hashed, and gets its own hash" do
    one = binding_set(50, 42)
    other = binding_set(50, 43)

    {a, b} =
      BindingSetHash.scoped(fn ->
        {BindingSetHash.content_sha256(one), BindingSetHash.content_sha256(other)}
      end)

    assert a == BindingSet.content_sha256(one)
    assert b == BindingSet.content_sha256(other)
    refute a == b
  end

  test "nothing is remembered after the call, and calls nest" do
    set = binding_set(300, 42)
    {_sha, once} = cost(fn -> BindingSetHash.content_sha256(set) end)

    BindingSetHash.scoped(fn ->
      BindingSetHash.scoped(fn -> BindingSetHash.content_sha256(set) end)
      # The inner call did not clear the outer memo.
      {_sha, again} = cost(fn -> BindingSetHash.content_sha256(set) end)
      assert again < once / 4
    end)

    {_sha, after_call} = cost(fn -> BindingSetHash.content_sha256(set) end)
    assert after_call > once / 2, "the set was remembered after the call returned"
  end
end
