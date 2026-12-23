Code.require_file("../../../../dev/seed/earendil_provider_ref.exs", __DIR__)

defmodule CadenceSimulator.DevSeed.EarendilProviderRefTest do
  use ExUnit.Case, async: true

  alias CadenceSimulator.Provider

  # The seed names the provider's spacecraft as the simulator does, whatever the fleet size: at
  # 1,000 the simulator's numbers are 4 digits wide, and a 3 digit reference matched only the last.
  test "the seed's provider reference is the simulator's spacecraft id at every size" do
    for count <- [1, 500, 999, 1_000, 1_023], index <- Enum.uniq([1, 7, count]) do
      scenario = %{"spacecraft_prefix" => "EARENDIL", "spacecraft_count" => count}

      assert EarendilProviderRef.name(index, count) ==
               Provider.configured_spacecraft_id(scenario, index)
    end
  end

  test "up to 999 spacecraft the number is 3 digits, at 1,000 it is 4" do
    assert EarendilProviderRef.name(7, 500) == "EARENDIL-007"
    assert EarendilProviderRef.name(7, 1_000) == "EARENDIL-0007"
  end
end
