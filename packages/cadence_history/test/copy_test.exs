defmodule Cadence.History.CopyTest do
  use ExUnit.Case, async: true

  alias Cadence.History.{Copy, Doc, Hash, Profile}

  test "COPY text escapes, nulls, arrays, jsonb and instants" do
    row = %{
      a: "x\ty\nz\\",
      b: nil,
      c: ["spacecraft_runtime:a", "q\"r"],
      d: %{"k" => "v\tw"},
      e: ~N[2026-12-01 01:02:03],
      f: true,
      g: 7
    }

    line = [:a, :b, :c, :d, :e, :f, :g] |> Copy.line(row) |> IO.iodata_to_binary()

    assert line ==
             "x\\ty\\nz\\\\\t\\N\t{\"spacecraft_runtime:a\",\"q\\\\\"r\"}\t{\"k\":\"v\\\\tw\"}\t2026-12-01T01:02:03\tt\t7\n"
  end

  test "documents are wrapped and encoded as the product stores them" do
    assert Doc.wrap(%{a: ~N[2026-12-01 01:02:03], b: :atom, c: [1, nil]}) ==
             %{"value" => %{"a" => "2026-12-01T01:02:03Z", "b" => "atom", "c" => [1, nil]}}
  end

  test "hash draws are deterministic and spread" do
    assert Hash.id("x", 1, [1, 2]) == Hash.id("x", 1, [1, 2])
    refute Hash.id("x", 1, [1, 2]) == Hash.id("x", 2, [1, 2])
    draws = for i <- 1..2000, do: Hash.unit(1, [i])
    assert Enum.all?(draws, &(&1 >= 0 and &1 < 1))
    assert_in_delta Enum.sum(draws) / 2000, 0.5, 0.05
    assert Hash.pick(%{a: 1, b: 1}, 0.1) == :a
    assert Hash.pick(%{a: 1, b: 1}, 0.9) == :b
  end

  test "the profile digest follows its content and the day count" do
    profile = Profile.load!(Path.expand("../../../dev/aged/profile.json", __DIR__))
    assert Profile.digest(profile) == Profile.digest(profile)
    refute Profile.digest(profile) == Profile.digest(Profile.with_days(profile, 7))
  end
end
