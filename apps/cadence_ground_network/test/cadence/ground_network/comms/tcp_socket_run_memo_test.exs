defmodule Cadence.GroundNetwork.Comms.TCPSocketRunMemoTest do
  @moduledoc """
  QA-MS3b03: a change-set run asks `normalize_config/1` for the same settings several times (the
  lock step, the run's check, the store). Inside a run's memo the repeats are answered, and the
  answer is the one computed without it; settings that differ are never confused.
  """
  use ExUnit.Case, async: true

  alias Cadence.GroundNetwork.Comms.TransportKinds.TCPSocket
  alias Cadence.Platform.RunMemo

  defp listen(port),
    do: %{
      "mode" => "listen",
      "direction_capability" => "inbound",
      "host" => "127.0.0.1",
      "port" => port,
      "framing_mode" => "fixed_size",
      "frame_size" => 64,
      "expected_peer_addresses" => ["127.0.0.1/32"]
    }

  test "the memoized answer is the unmemoized one, for each settings map" do
    plain = for port <- [5_001, 5_002], do: TCPSocket.normalize_config(listen(port))

    memoized =
      RunMemo.with_memo(fn ->
        for port <- [5_001, 5_002, 5_001, 5_002], do: TCPSocket.normalize_config(listen(port))
      end)

    assert memoized == plain ++ plain
    assert [{:ok, %{"port" => 5_001}}, {:ok, %{"port" => 5_002}} | _] = memoized
  end

  test "a refusal is memoized as a refusal, and an invalid port is not confused with a valid one" do
    bad = Map.put(listen(5_003), "port", "not-a-port")

    RunMemo.with_memo(fn ->
      assert {:error, _reason} = TCPSocket.normalize_config(bad)
      assert {:ok, %{"port" => 5_003}} = TCPSocket.normalize_config(listen(5_003))
      assert {:error, _reason} = TCPSocket.normalize_config(bad)
    end)
  end

  test "outside a run nothing is kept" do
    assert {:ok, %{"port" => 5_004}} = TCPSocket.normalize_config(listen(5_004))
    assert Process.get({RunMemo, :memo}) == nil
  end
end
