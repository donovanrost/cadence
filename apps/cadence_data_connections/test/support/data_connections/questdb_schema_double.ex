defmodule Cadence.TestSupport.QuestDBSchemaDouble do
  @moduledoc """
  The Data connections app's test double for the QuestDB schema a managed source is provisioned with
  (`Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema`): a path that names no
  real migrations and a migrator that applies none. The real schema is the telemetry store's,
  registered by the apps that hold it (the root's config names it); its own tests pin it.
  """

  @behaviour Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema

  @impl true
  def migrations_path, do: "priv/questdb/migrations"

  @impl true
  def apply_migrations(_opts), do: {:ok, []}
end
