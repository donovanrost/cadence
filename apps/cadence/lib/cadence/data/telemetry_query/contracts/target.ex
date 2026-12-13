defmodule Cadence.Data.TelemetryQuery.Contracts.Target do
  @moduledoc """
  The resolved physical source a query runs against.

  Reads resolves the source binding (which data source, binding and dataset)
  and, for an authenticated store, the connection material. Data never looks a
  binding or a credential up. Connection fields are execution-only: they reach
  the store and nothing else.

  The store policies are the ones captured by the runtime composition. When
  `nil`, the configured policy is used.
  """

  defstruct data_source_id: nil,
            binding_id: nil,
            dataset: nil,
            history_store_policy: nil,
            current_value_store_policy: nil,
            http_endpoint: nil,
            headers: nil,
            connection_profile: nil,
            connection_material: nil

  @type t :: %__MODULE__{
          data_source_id: binary() | nil,
          binding_id: binary() | nil,
          dataset: binary() | nil,
          history_store_policy: map() | nil,
          current_value_store_policy: map() | nil,
          http_endpoint: binary() | nil,
          headers: [{binary(), binary()}] | nil,
          connection_profile: map() | nil,
          connection_material: keyword() | nil
        }
end
