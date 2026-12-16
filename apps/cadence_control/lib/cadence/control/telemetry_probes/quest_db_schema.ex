defmodule Cadence.Control.TelemetryProbes.QuestDBSchema do
  @moduledoc """
  The telemetry store's QuestDB schema, as Data connections' managed QuestDB provisioning asks
  for it (`Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema`): the migrations the telemetry
  history store owns, applied to the source being provisioned.
  """

  @behaviour Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema

  alias Cadence.Data.Telemetry, as: DataTelemetry

  @impl true
  def migrations_path, do: DataTelemetry.questdb_migrations_path()

  @impl true
  def apply_migrations(opts), do: DataTelemetry.questdb_apply_migrations(opts)
end
