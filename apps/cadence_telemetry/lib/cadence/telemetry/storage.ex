defmodule Cadence.Telemetry.Storage do
  @moduledoc """
  Data's boundary for telemetry storage: the current-value store, the sample history and the
  observation writer that persists them, plus the QuestDB schema they sit on.

  Keyed reads over these stores are `Cadence.Telemetry.Query`. This module holds what is not a
  read: replacing the current values a projection computed, the runtime health snapshot, store policies, and the QuestDB schema and SQL entry points control provisions
  and probes with. The value types (`Sample`, the facts, selection helpers) are
  `Cadence.Telemetry.Storage.Contracts.*`.
  """

  alias Cadence.MissionRuntime.Composition
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Storage.{CurrentValueStore, HistoryStore, Storage}
  alias Cadence.Telemetry.Storage.Runtime.Health
  alias Cadence.Telemetry.Storage.Runtime.Plugin
  alias Cadence.Telemetry.Storage.Storage.QuestDB.{RestClient, SchemaMigrator}

  @type current_value_store_policy :: CurrentValueStore.policy()
  @type storage_policy :: Storage.policy()
  @type history_store_policy :: HistoryStore.policy()
  @type questdb_migration :: SchemaMigrator.migration()

  @doc "Replaces one point's current value (or clears it with `nil`)."
  @spec replace_current_value(binary(), binary(), Sample.t() | nil, keyword()) ::
          :ok | {:error, term()}
  def replace_current_value(mission_id, point_id, sample_or_nil, opts),
    do: CurrentValueStore.replace_value(mission_id, point_id, sample_or_nil, opts)

  @doc "Replaces the current values of a scope in one store transaction."
  @spec replace_current_values_for_scope(binary(), [Sample.t()], keyword()) ::
          :ok | {:error, term()}
  def replace_current_values_for_scope(mission_id, samples, opts),
    do: CurrentValueStore.replace_values_for_scope(mission_id, samples, opts)

  @doc """
  The telemetry policies a Data composition captured, as the options a Reads composition takes
  (`:current_value_store_policy`, `:telemetry_storage_policy`, `:history_store_policy`).
  """
  @spec composed_policies(Composition.t()) :: keyword()
  def composed_policies(%Composition{} = composition) do
    policy = Composition.plugin_policy(composition, Plugin)

    [
      current_value_store_policy: policy.current_value_store_policy,
      telemetry_storage_policy: policy.telemetry_storage_policy,
      history_store_policy: policy.history_store_policy
    ]
  end

  @doc "The telemetry runtime health snapshot."
  def runtime_health_snapshot, do: Health.snapshot()

  @doc "The current-value store policy of a configuration."
  @spec current_value_store_policy(keyword() | map()) :: current_value_store_policy()
  def current_value_store_policy(config), do: CurrentValueStore.policy(config)

  @doc "The configured current-value store policy."
  @spec configured_current_value_store_policy() :: current_value_store_policy()
  def configured_current_value_store_policy, do: CurrentValueStore.configured_policy()

  @doc "The telemetry storage policy of a configuration."
  @spec storage_policy(keyword() | map(), keyword()) :: storage_policy()
  def storage_policy(config, opts \\ []), do: Storage.policy(config, opts)

  @doc "The history store policy of a configuration."
  @spec history_store_policy(keyword() | map(), keyword()) :: history_store_policy()
  def history_store_policy(config, opts \\ []), do: HistoryStore.policy(config, opts)

  @doc "The configured history store policy."
  @spec configured_history_store_policy() :: history_store_policy()
  def configured_history_store_policy, do: HistoryStore.configured_policy()

  @doc "Runs SQL against QuestDB's REST endpoint."
  def questdb_exec(sql, opts), do: RestClient.exec(sql, opts)

  @doc "Applies the pending QuestDB schema migrations."
  def questdb_apply_migrations(opts), do: SchemaMigrator.apply_pending(opts)

  @doc "The directory the QuestDB schema migrations are read from."
  def questdb_migrations_path, do: SchemaMigrator.default_migrations_path()

  @doc "The columns the observation table must have."
  def questdb_required_columns, do: SchemaMigrator.required_columns()
end
