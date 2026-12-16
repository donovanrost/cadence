defmodule Cadence.TestSupport.TelemetryPersistencePolicies do
  @moduledoc false

  alias Cadence.MissionRuntime.Engine.{Persistence, Plugins, Sinks}
  alias Cadence.MissionRuntime.IngressArchive
  alias Cadence.MissionRuntime.Protocol.RecordArchive
  alias Cadence.Platform.EventBus
  alias Cadence.Telemetry.Storage.{CurrentValueStore, HistoryStore, Storage}

  def postgres(opts \\ []) do
    current_value_store =
      CurrentValueStore.policy(module: Cadence.Telemetry.Storage.CurrentValueStore.Postgres)

    telemetry_storage =
      Storage.policy(
        [
          writer: Cadence.Telemetry.Storage.Storage.Writers.PostgresReadModel,
          organization_id: Keyword.get(opts, :organization_id, "org-test"),
          realm: Keyword.get(opts, :realm, :flight),
          data_source_id: Keyword.get(opts, :data_source_id, "managed_questdb_primary"),
          binding_id: Keyword.get(opts, :binding_id, "default_flight_telemetry")
        ],
        current_value_store_policy: current_value_store
      )

    ingress_archive =
      IngressArchive.policy(module: Cadence.MissionRuntime.IngressArchive.Postgres)

    record_archive =
      RecordArchive.policy(module: Cadence.MissionRuntime.Protocol.RecordArchive.Postgres)

    history_store =
      HistoryStore.policy(
        [module: Cadence.Telemetry.Storage.HistoryStore.Postgres],
        storage_policy: telemetry_storage
      )

    %{
      current_value_store: current_value_store,
      telemetry_storage: telemetry_storage,
      history_store: history_store,
      ingress_archive: ingress_archive,
      record_archive: record_archive,
      persistence: persistence(ingress_archive, record_archive, telemetry_storage)
    }
  end

  @doc """
  A runtime persistence policy whose sinks are the configured plug-ins' over the given telemetry
  storage policy, which takes the policy's event bus (`:event_bus`, default the platform's).
  Nothing is composed, so a pairing the composition would refuse can be built.
  """
  def persistence(ingress_archive, record_archive, telemetry_storage, opts \\ []) do
    event_bus = Keyword.get(opts, :event_bus, EventBus)
    policy = %{telemetry_storage_policy: Map.put(telemetry_storage, :event_bus, event_bus)}

    Persistence.policy(
      ingress_archive,
      record_archive,
      Sinks.init_all(Enum.map(Plugins.all(), &{&1, policy})),
      event_bus: event_bus
    )
  end
end
