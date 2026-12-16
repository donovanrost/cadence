defmodule CadenceWeb.Console.Telemetry.ProtocolAnomalyJSON do
  @moduledoc "Wire shape of the protocol-anomaly reads. Contract: docs/apogee/api/ops.md."

  alias CadenceWeb.Console.WireValue

  @spec list(map()) :: map()
  def list(%{anomalies: anomalies}), do: %{anomalies: Enum.map(anomalies, &anomaly/1)}

  @spec summary(map()) :: map()
  def summary(%{from: from, to: to, groups: groups}), do: %{from: from, to: to, groups: groups}

  @spec open_refusals(map()) :: map()
  def open_refusals(result),
    do: Map.take(result, [:observed_at, :window_s, :receipts, :truncated, :refusals])

  defp anomaly(row), do: %{row | detail: WireValue.encode(row.detail)}
end
