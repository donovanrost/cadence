defmodule Cadence.MissionRuntime.Protocol.ProtocolAnomalyKindsTest do
  use ExUnit.Case, async: true

  alias Cadence.MissionRuntime.Protocol.Contracts.ProtocolAnomaly

  # The console wire's closed vocabulary (#1211) is the type's: a kind added to one and not the
  # other fails here.
  test "kinds/0 is exactly the anomaly_kind type" do
    {:ok, types} = Code.Typespec.fetch_types(ProtocolAnomaly)

    {:ok, {:type, _, :union, members}} =
      Enum.find_value(types, fn
        {:type, {:anomaly_kind, type, _}} -> {:ok, type}
        _other -> nil
      end)
      |> then(&(&1 || :error))

    declared = for {:atom, _, kind} <- members, do: kind

    assert Enum.sort(ProtocolAnomaly.kinds()) == Enum.sort(declared)
    assert length(ProtocolAnomaly.kinds()) == length(Enum.uniq(ProtocolAnomaly.kinds()))
  end
end
