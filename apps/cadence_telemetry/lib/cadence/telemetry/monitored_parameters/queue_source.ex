defmodule Cadence.Telemetry.MonitoredParameters.QueueSource do
  @moduledoc """
  The `limits_not_configured` issue of the operator's queue (an attention source of the telemetry
  area; ux U11): **P3**, state `off`, raised while the mission has no active monitoring plan
  (`Cadence.Telemetry.MonitoredParameters.configured?/2`). It names no spacecraft.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  alias Cadence.Attention.Issues.Contracts.{Issue, Query}
  alias Cadence.Telemetry.MonitoredParameters

  @source "monitoring_limits"

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def issues(%Query{} = query) do
    if MonitoredParameters.configured?(query.organization_id, query.mission_id) do
      []
    else
      [
        %Issue{
          source: @source,
          key: "limits_not_configured",
          id: "limits_not_configured",
          kind: :limits_not_configured,
          priority: 3,
          state: :off,
          cause_key: "limits_not_configured",
          count: 0
        }
      ]
    end
  end
end
