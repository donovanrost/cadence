defmodule Cadence.DataConnections.DataSourceOperations do
  @moduledoc """
  Control boundary for actively probing Data Source health and capabilities.

  A probe samples an external read source and records downstream diagnostic
  facts; it does not change operational intent or make source configuration
  authoritative outside the management plane.
  """

  alias Cadence.DataConnections.DataSourceOperations.ManagedQuestDBProvisioningJobs
  alias Cadence.DataConnections.DataSourceOperations.SourceOperations
  alias Cadence.DataConnections.DataSourceOperations.TSDBBackendLifecycleJobs
  alias Cadence.DataConnections.DataSources
  alias Cadence.DataConnections.DataSources.Contracts.SourceProbe

  # The two durable job types whose handler runs with a policy captured at boot: the job module and
  # the key of its settings under `config :cadence_data_connections`.
  @captured_policies [
    {:managed_questdb_provisioning, ManagedQuestDBProvisioningJobs,
     :managed_questdb_provisioning},
    {:tsdb_backend_lifecycle, TSDBBackendLifecycleJobs, :tsdb_backend_lifecycle}
  ]

  @doc """
  The job handlers the node runs, given the registered ones (`config :cadence_data_connections,
  :job_handlers`, merged by `Cadence.RootComposition.job_handlers/0`): the managed QuestDB
  provisioning and TSDB backend lifecycle handlers, when they are the registered `{module,
  :execute_enqueued_run}` entries, are replaced by handlers that run with the policy captured from
  the area's settings now, so a run does not reread global configuration. A handler registered any
  other way (a test double) is left as it is.
  """
  @spec job_handlers(%{optional(atom()) => term()}) :: %{optional(atom()) => term()}
  def job_handlers(handlers) when is_map(handlers) do
    Enum.reduce(@captured_policies, handlers, fn {job_type, module, config_key}, acc ->
      case Map.get(acc, job_type) do
        {^module, :execute_enqueued_run} ->
          policy =
            :cadence_data_connections
            |> Application.get_env(config_key, [])
            |> module.policy()

          Map.put(acc, job_type, module.handler(policy))

        _custom_or_missing_handler ->
          acc
      end
    end)
  end

  @spec probe(binary(), map(), keyword()) :: term()
  def probe(data_source_id, attrs \\ %{}, opts \\ [])
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    with {:ok, prepared_probe} <- prepare_probe(data_source_id, attrs, opts) do
      prepared_probe
      |> observe_probe()
      |> then(&persist_probe(prepared_probe, &1))
    end
  end

  @doc false
  @spec prepare_probe(binary(), map(), keyword()) ::
          {:ok, SourceOperations.prepared_probe()} | {:error, term()}
  def prepare_probe(data_source_id, attrs, opts)
      when is_binary(data_source_id) and is_map(attrs) and is_list(opts) do
    SourceOperations.prepare_data_source_probe(
      data_source_id,
      attrs,
      opts,
      &DataSources.fetch_data_source/1
    )
  end

  @doc false
  @spec observe_probe(SourceOperations.prepared_probe()) :: SourceProbe.t()
  def observe_probe(prepared_probe) do
    SourceOperations.observe_data_source_probe(prepared_probe)
  end

  @doc false
  @spec persist_probe(SourceOperations.prepared_probe(), SourceProbe.t()) :: term()
  def persist_probe(prepared_probe, %SourceProbe{} = probe) do
    SourceOperations.persist_data_source_probe(
      prepared_probe,
      probe,
      &DataSources.persist_data_source/2
    )
  end
end
