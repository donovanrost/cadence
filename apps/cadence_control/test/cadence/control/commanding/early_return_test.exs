defmodule Cadence.Control.Commanding.EarlyReturnTest do
  use Cadence.UnitCase, async: true

  alias Cadence.Control.Commanding.Release

  test "returns empty verifier evaluations before opening repository transactions" do
    assert {:ok, []} = Release.evaluate_command_verifiers([])
    assert {:ok, []} = Release.evaluate_transport_command_verifiers([], [])
  end
end
