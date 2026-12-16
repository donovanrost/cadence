defmodule Cadence.DataConnections.DataSourceOperations.Contracts.QuestDBSchema do
  @moduledoc """
  The QuestDB schema a managed QuestDB source is provisioned with, registered in
  `config :cadence_data_connections, :questdb_schema` (ADR-026 section 2).

  The schema is the telemetry store's (Telemetry owns it, `Cadence.Control.TelemetryProbes.QuestDBSchema`);
  Data connections provisions the source it is applied to and names no implementation.

    * `migrations_path/0`: the directory the schema migrations are read from.
    * `apply_migrations/1`: applies the pending migrations with the connection options; answers the
      ones applied.

  Inversion (DEC-SP-4): config :cadence_data_connections, :questdb_schema
  """

  @type migration :: %{
          version: binary(),
          name: binary(),
          path: binary(),
          sql: binary(),
          checksum: binary()
        }

  @callback migrations_path() :: binary()
  @callback apply_migrations(opts :: keyword()) :: {:ok, [migration()]} | {:error, term()}
end
